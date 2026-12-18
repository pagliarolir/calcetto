import { ChangeDetectionStrategy, Component, computed, inject, input, signal, viewChild } from '@angular/core';
import { Session } from '../core/session';
import { Avatar } from './avatar';
import { Zoom } from './zoom';

/** Foto profilo che, toccata, si ingrandisce (`<app-zoom>`). Senza foto restano le iniziali, ferme. */
@Component({
  selector: 'app-avatar-zoom',
  imports: [Avatar, Zoom],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    @if (hasPhoto()) {
      <button #b type="button" class="av-btn" (click)="show(b)" (contextmenu)="$event.preventDefault()"
              [attr.aria-label]="'Ingrandisci la foto di ' + session.name(userId())">
        <app-avatar [userId]="userId()" [size]="size()" />
      </button>
      <app-zoom #zoom [label]="'Foto di ' + session.name(userId())" (closed)="open.set(false)">
        @if (open()) { <app-avatar zoom-pic class="big" [userId]="userId()" [size]="300" /> }
        @if (open()) { <p class="who">{{ session.name(userId()) }}</p> }
      </app-zoom>
    } @else {
      <app-avatar [userId]="userId()" [size]="size()" />
    }
  `,
  styles: `
    :host { display: contents; }
    .av-btn { appearance: none; border: 0; padding: 0; margin: 0; background: none; border-radius: 50%; cursor: zoom-in; display: block; flex: none;
              -webkit-touch-callout: none; }
    .av-btn:focus-visible { outline: 3px solid var(--focus); outline-offset: 2px; }
    app-avatar.big { width: 100% !important; height: 100% !important; box-shadow: 0 0 0 3px var(--surface); }
    .who { margin: 0; text-align: center; color: var(--ink); font: 500 var(--step-1)/1.2 var(--font-display);
           background: var(--surface); border-radius: 12px; padding: 8px 16px; width: fit-content; margin-inline: auto; }
  `,
})
export class AvatarZoom {
  protected readonly session = inject(Session);
  readonly userId = input.required<string>();
  readonly size = input(88);
  protected readonly open = signal(false);
  private readonly zoom = viewChild<Zoom>('zoom');
  protected readonly hasPhoto = computed(() => !!this.session.avatarUrls().get(this.userId()));

  protected show(from: Element): void {
    this.open.set(true);
    void this.zoom()?.show(from);
  }
}
