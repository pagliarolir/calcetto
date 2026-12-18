import { ChangeDetectionStrategy, Component, computed, input } from '@angular/core';
import { Icon } from './icon';

/**
 * Il disegno di uno sticker dentro il suo tondo (il tondo lo fa chi lo usa).
 * - sbloccato: l'immagine, che non si può salvare tenendo premuto né trascinare;
 * - da sbloccare con immagine: una sagoma nera con il contorno bianco. Non è un'immagine ma un riquadro nero
 *   ritagliato con la forma dello sticker (`mask`): tenendo premuto non c'è nessuna foto da aprire o salvare;
 * - senza immagine: la stella (sbloccato) o il lucchetto.
 */
@Component({
  selector: 'app-sticker-pic',
  imports: [Icon],
  changeDetection: ChangeDetectionStrategy.OnPush,
  host: { '[class.big]': 'big()' },
  template: `
    @if (shown()) {
      @if (url(); as u) { <img [src]="u" alt="" draggable="false" loading="lazy" decoding="async" /> } @else { <span class="star" aria-hidden="true">★</span> }
    } @else if (mask(); as m) {
      <span class="sil" aria-hidden="true"><span class="fill" [style.--m]="m"></span></span>
    } @else {
      <span class="lock" aria-hidden="true"><app-icon name="lock" [size]="big() ? 34 : 22" /></span>
    }
  `,
  styles: `
    :host { width: 100%; height: 100%; display: grid; place-items: center; border-radius: 50%;
            -webkit-touch-callout: none; user-select: none; -webkit-user-select: none; }
    img { width: 100%; height: 100%; object-fit: contain; border-radius: 50%; display: block;
          pointer-events: none; -webkit-user-drag: none; }
    .star { color: var(--armband-ink); font-size: var(--star, 1.6rem); line-height: 1; }
    :host(.big) .star { font-size: 3rem; }
    .lock { display: grid; place-items: center; color: inherit; }
    /* sagoma: il contorno bianco di circa 3 px viene dalle ombre sul contenitore, la forma dal ritaglio sul nero */
    .sil { width: 74%; height: 74%; display: block;
           filter: drop-shadow(1.5px 0 0 #fff) drop-shadow(-1.5px 0 0 #fff) drop-shadow(0 1.5px 0 #fff) drop-shadow(0 -1.5px 0 #fff); }
    :host(.big) .sil { filter: drop-shadow(2px 0 0 #fff) drop-shadow(-2px 0 0 #fff) drop-shadow(0 2px 0 #fff) drop-shadow(0 -2px 0 #fff); }
    .fill { display: block; width: 100%; height: 100%; background: #000;
            -webkit-mask: var(--m) center / contain no-repeat; mask: var(--m) center / contain no-repeat; }
  `,
})
export class StickerPic {
  /** indirizzo dell'immagine (null se lo sticker non ce l'ha) */
  readonly url = input<string | null>(null);
  /** true = si vede l'immagine vera; false = sagoma o lucchetto */
  readonly shown = input(false);
  /** versione grande (contorno e simboli più spessi) */
  readonly big = input(false);
  protected readonly mask = computed(() => {
    const u = this.url();
    return u ? `url("${u.replace(/["\\\n]/g, encodeURIComponent)}")` : null;
  });
}
