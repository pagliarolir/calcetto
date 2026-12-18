import { ChangeDetectionStrategy, Component, computed, inject, input, OnInit, signal, viewChild } from '@angular/core';
import { Achievements } from '../core/achievements';
import { fmtWhen } from '../core/format';
import { Achievement } from '../core/models';
import { StickerPic } from './sticker-pic';
import { Zoom } from './zoom';

/**
 * Gli sticker sbloccati da un giocatore, sotto la sua foto. Toccandone uno si ingrandisce (`<app-zoom>`),
 * con il nome, come si ottiene e quando l'ha vinto (non si cambia pagina).
 */
@Component({
  selector: 'app-sticker-strip',
  imports: [StickerPic, Zoom],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    @if (ach.of(userId()).length) {
      <div class="strip" role="list" aria-label="Sticker sbloccati">
        @for (a of ach.of(userId()); track a.id) {
          <span class="slot" role="listitem">
            <button #st type="button" class="st" [attr.aria-label]="a.name" (click)="show(a, st)" (contextmenu)="$event.preventDefault()">
              <app-sticker-pic [url]="ach.imageUrl(a)" [shown]="true" />
            </button>
          </span>
        }
      </div>
    }
    <app-zoom #zoom [label]="sel()?.name ?? 'Sticker'" (closed)="sel.set(null)">
      @if (sel(); as a) {
        <span zoom-pic class="big"><app-sticker-pic [url]="ach.imageUrl(a)" [shown]="true" [big]="true" /></span>
      }
      @if (sel(); as a) {
        <div class="card">
          <strong>{{ a.name }}</strong>
          @if (ach.missions().get(a.id); as m) { <p>{{ m }}</p> }
          @if (unlockedAt(a.id); as d) { <p class="muted">Sbloccato {{ when(d) }}</p> }
        </div>
      }
    </app-zoom>
  `,
  styles: `
    .strip { display: flex; flex-wrap: wrap; gap: 8px; }
    .slot { position: relative; }
    .st { width: 34px; height: 34px; padding: 0; border: 0; cursor: pointer; border-radius: 50%; display: grid; place-items: center; overflow: hidden;
          background: radial-gradient(circle at 35% 30%, #fff8d6, #f2c94c 70%); box-shadow: 0 0 0 2px var(--armband), 0 3px 8px rgb(0 0 0 / 15%);
          -webkit-touch-callout: none; }
    .st app-sticker-pic { --star: 0.95rem; }
    .big { width: 100%; height: 100%; border-radius: 50%; display: grid; place-items: center; overflow: hidden;
           background: radial-gradient(circle at 35% 30%, #fff8d6, #f2c94c 70%); box-shadow: 0 0 0 3px var(--armband), 0 6px 14px rgb(0 0 0 / 18%); }
    .card { background: var(--surface); color: var(--ink); border-radius: 16px; padding: 16px; box-shadow: 0 0 0 1px var(--line);
            display: flex; flex-direction: column; gap: 8px; text-align: center; }
    .card strong { font: 500 var(--step-1)/1.2 var(--font-display); }
    .card p { margin: 0; line-height: 1.4; }
  `,
})
export class StickerStrip implements OnInit {
  protected readonly ach = inject(Achievements);
  readonly userId = input.required<string>();
  protected readonly sel = signal<Achievement | null>(null);
  private readonly zoom = viewChild.required<Zoom>('zoom');
  protected readonly when = fmtWhen;
  private readonly rows = computed(() => this.ach.unlocked().filter((r) => r.user_id === this.userId()));

  protected unlockedAt(achievementId: string): string | null {
    return this.rows().find((r) => r.achievement_id === achievementId)?.unlocked_at ?? null;
  }

  protected show(a: Achievement, from: Element): void {
    this.sel.set(a);
    void this.zoom().show(from);
  }

  ngOnInit(): void {
    if (!this.ach.loaded()) void this.ach.load().catch(() => undefined);
  }
}
