import { ApplicationRef, ChangeDetectionStrategy, Component, ElementRef, inject, input, output, viewChild } from '@angular/core';
import { EASE, EASE_IN, loadMotion, motionOk } from '../core/motion';
import { Icon } from './icon';

/**
 * Ingrandimento a tutto schermo di uno sticker o di una foto profilo.
 * Il tondo (`[zoom-pic]`) cresce dal punto toccato fino al centro (GSAP, solo «scala» e spostamento, 0,42 s),
 * il velo e il resto (contenuto senza attributo) compaiono con una dissolvenza; chiudendo torna al suo posto.
 * Si chiude anche toccando il tondo grande o il vuoto attorno.
 * Con «riduci movimento» si apre e si chiude e basta. Si chiude con la X, con Esc o toccando fuori.
 *
 * Uso: `<app-zoom #z label="…" (closed)="…"><span zoom-pic>…</span><div>…</div></app-zoom>` e `z.show(elementoToccato)`.
 */
@Component({
  selector: 'app-zoom',
  imports: [Icon],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <dialog #dlg class="zoom" [attr.aria-label]="label()" (cancel)="cancel($event)" (close)="closed.emit()" (contextmenu)="$event.preventDefault()">
      <div class="veil" (click)="hide()"></div>
      <button type="button" class="x-close" (click)="hide()" aria-label="Chiudi"><span><app-icon name="x" [size]="16" /></span></button>
      <div class="body" data-lenis-prevent (click)="bodyClick($event)">
        <div class="zpic"><ng-content select="[zoom-pic]" /></div>
        <div class="zinfo"><ng-content /></div>
      </div>
    </dialog>
  `,
  styles: `
    dialog.zoom { position: fixed; inset: 0; width: 100%; height: 100%; max-width: none; max-height: none; margin: 0; padding: 0;
                  border: 0; border-radius: 0; background: transparent; color: var(--ink); overflow: hidden; box-shadow: none; }
    dialog.zoom[open] { display: block; animation: none; }
    dialog.zoom::backdrop { background: transparent; animation: none; }
    dialog.zoom:focus { outline: none; }
    .veil { position: absolute; inset: 0; background: var(--backdrop); }
    .x-close { top: calc(8px + env(safe-area-inset-top)); }
    .body { position: relative; height: 100%; overflow-y: auto; overscroll-behavior: contain; display: flex; flex-direction: column; align-items: center;
            justify-content: safe center; gap: 16px; padding: calc(64px + env(safe-area-inset-top)) 16px calc(24px + env(safe-area-inset-bottom)); }
    .zpic { flex: none; width: min(72vw, 300px, 46dvh); aspect-ratio: 1; display: grid; place-items: center; }
    .zinfo { width: min(100%, 420px); }
    .zinfo:empty { display: none; }
  `,
})
export class Zoom {
  private readonly app = inject(ApplicationRef);
  readonly label = input('Ingrandimento');
  readonly closed = output<void>();
  private readonly dlg = viewChild.required<ElementRef<HTMLDialogElement>>('dlg');
  private origin: Element | null = null;
  private closing = false;

  /** apre l'ingrandimento partendo dall'elemento toccato (il tondo piccolo) */
  async show(origin?: Element | null): Promise<void> {
    const d = this.dlg().nativeElement;
    if (d.open) return;
    this.origin = origin ?? null;
    this.closing = false;
    const m = motionOk() && origin ? await loadMotion() : null;
    // il contenuto proiettato (lo sticker scelto) deve esserci prima di misurare
    this.app.tick();
    d.tabIndex = -1;
    d.showModal();
    d.focus({ preventScroll: true });
    if (!m || !origin) return;
    const { gsap } = m;
    const pic = d.querySelector<HTMLElement>('.zpic')!;
    const rest = [d.querySelector('.zinfo'), d.querySelector('.x-close')];
    const from = this.delta(origin, pic);
    gsap.fromTo(d.querySelector('.veil'), { opacity: 0 }, { opacity: 1, duration: 0.3, ease: EASE, clearProps: 'opacity' });
    gsap.fromTo(rest, { opacity: 0 }, { opacity: 1, duration: 0.24, delay: 0.14, ease: EASE, clearProps: 'opacity' });
    if (from) gsap.fromTo(pic, from, { x: 0, y: 0, scale: 1, duration: 0.42, ease: EASE, clearProps: 'transform' });
  }

  /** chiude: il tondo torna al suo posto (se c'è ancora) */
  async hide(): Promise<void> {
    const d = this.dlg().nativeElement;
    if (!d.open || this.closing) return;
    this.closing = true;
    const m = motionOk() ? await loadMotion() : null;
    if (m) {
      const { gsap } = m;
      const pic = d.querySelector<HTMLElement>('.zpic')!;
      const to = this.origin?.isConnected ? this.delta(this.origin, pic) : null;
      const anims: Promise<unknown>[] = [
        gsap.to([d.querySelector('.veil'), d.querySelector('.zinfo'), d.querySelector('.x-close')], { opacity: 0, duration: 0.22, ease: EASE_IN }).then(),
        gsap.to(pic, to ? { ...to, duration: 0.26, ease: EASE_IN } : { scale: 0.85, opacity: 0, duration: 0.2, ease: EASE_IN }).then(),
      ];
      await Promise.all(anims);
      d.close();
      gsap.set([pic, d.querySelector('.veil'), d.querySelector('.zinfo'), d.querySelector('.x-close')], { clearProps: 'transform,opacity' });
    } else {
      d.close();
    }
    this.closing = false;
  }

  protected cancel(e: Event): void {
    e.preventDefault();
    void this.hide();
  }

  /** un tocco sul vuoto attorno al contenuto chiude, come il velo */
  protected bodyClick(e: MouseEvent): void {
    const t = e.target as HTMLElement;
    if (t.classList.contains('body') || t.closest('.zpic')) void this.hide();
  }

  /** spostamento e scala che portano il tondo grande sopra quello piccolo */
  private delta(origin: Element, pic: HTMLElement): { x: number; y: number; scale: number } | null {
    const o = origin.getBoundingClientRect();
    const t = pic.getBoundingClientRect();
    if (!o.width || !t.width) return null;
    return { x: o.left + o.width / 2 - (t.left + t.width / 2), y: o.top + o.height / 2 - (t.top + t.height / 2), scale: o.width / t.width };
  }
}
