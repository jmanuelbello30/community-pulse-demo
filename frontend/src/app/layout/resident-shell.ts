import { ChangeDetectionStrategy, Component, inject } from '@angular/core';
import { RouterLink, RouterOutlet } from '@angular/router';
import { SessionService } from '../core/auth/session.service';
import { formatLongInstant } from '../core/period/calendar-date';
import { ResidentSanction } from '../features/resident-complaints/resident-sanction';
import { LogoMarkComponent } from '../shared/ui/brand';
import { IconComponent } from '../shared/ui/icon';

@Component({
  selector: 'cp-resident-shell',
  imports: [RouterLink, RouterOutlet, LogoMarkComponent, IconComponent],
  providers: [ResidentSanction],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    @if (session.user(); as user) {
      <a class="skip" href="#resident-content">Saltar al contenido</a>
      <header class="shell-header">
        <div class="bar">
          <a routerLink="/residente/reclamos" class="brand">
            <span class="mark"><cp-logo-mark /></span>
            <span class="brand-copy"><strong>Community Pulse</strong><small>{{ user.communityName }}</small></span>
          </a>
          <div class="account">
            <span class="name">{{ user.name }}</span>
            <button type="button" aria-label="Cerrar sesión" (click)="session.logout()">
              <cp-icon name="log-out" /><span>Cerrar sesión</span>
            </button>
          </div>
        </div>
      </header>
      <main id="resident-content" tabindex="-1">
        @if (sanction.restriction(); as restriction) {
          <aside class="restriction" aria-label="Sanción temporal">
            <p role="status"><strong>Sanción temporal.</strong>
              @if (restriction.endsAt; as end) { Hasta el {{ date(end) }} (hora de Santiago). }
              Puedes consultar los reclamos, pero no publicar ni apoyar.
            </p>
            <button type="button" [disabled]="sanction.checking()" (click)="sanction.refresh()">
              {{ sanction.checking() ? 'Consultando…' : 'Consultar sanción' }}
            </button>
          </aside>
        }
        <router-outlet />
      </main>
    }
  `,
  styles: `
    :host { display: block; min-height: 100dvh; background: var(--color-canvas); }
    .shell-header { background: var(--color-forest); color: var(--color-on-dark); }
    .bar { max-width: var(--layout-content-max); margin-inline: auto; padding: var(--space-sm) var(--layout-gutter); min-height: var(--layout-header-height); display: flex; align-items: center; justify-content: space-between; gap: var(--space-md); }
    .brand, .account, button { display: flex; align-items: center; gap: var(--space-sm); }
    .brand { min-width: 0; color: inherit; text-decoration: none; }
    .brand-copy { min-width: 0; display: grid; overflow-wrap: anywhere; }
    .brand-copy strong { font-family: var(--font-heading); }
    .brand-copy small, .name { color: var(--color-on-dark-muted); }
    .mark { flex: none; display: inline-flex; padding: var(--space-sm); border-radius: var(--radius-md); background: var(--color-mint); color: var(--color-forest); }
    .account { flex: none; }
    button { justify-content: center; min-height: var(--control-height); min-width: var(--control-height); padding-inline: var(--space-sm); border: 1px solid currentColor; background: transparent; color: inherit; border-radius: var(--radius-md); font-weight: 600; }
    .shell-header :focus-visible { outline-color: var(--color-on-dark); }
    .skip { position: absolute; z-index: 2; top: var(--space-sm); left: var(--layout-gutter); transform: translateY(-200%); padding: var(--space-sm); background: var(--color-surface); }
    .skip:focus { transform: none; }
    .restriction { display: flex; flex-wrap: wrap; gap: var(--space-md); align-items: center; justify-content: space-between; max-width: var(--layout-content-max); margin: var(--space-md) auto 0; padding: var(--space-md) var(--layout-gutter); background: var(--color-warning-bg); color: var(--color-warning-text); }
    @media (max-width: 40rem) { .account span { display: none; } }
  `,
})
export class ResidentShell {
  protected readonly session = inject(SessionService);
  protected readonly sanction = inject(ResidentSanction);
  protected readonly date = formatLongInstant;
}
