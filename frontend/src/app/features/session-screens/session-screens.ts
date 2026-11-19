import { ChangeDetectionStrategy, Component, inject, signal } from '@angular/core';
import { Router } from '@angular/router';
import { SessionService } from '../../core/auth/session.service';
import { LogoMarkComponent } from '../../shared/ui/brand';
import { IconComponent } from '../../shared/ui/icon';

const SCREEN_STYLES = `
  :host { display: block; min-height: 100vh; min-height: 100dvh; background: var(--color-canvas); }
  main { display: flex; min-height: inherit; align-items: center; justify-content: center; padding: var(--space-lg) var(--layout-gutter); }
  .card { width: 100%; max-width: 30rem; padding: var(--space-xl) var(--space-lg); text-align: center; background: var(--color-surface); border: 1px solid var(--color-border); border-radius: var(--radius-xl); box-shadow: var(--shadow-overlay); }
  .mark { display: inline-flex; padding: 0.625rem; border-radius: var(--radius-lg); background: var(--color-forest-login); color: var(--color-mint-text); }
  h1 { margin-top: var(--space-md); font-size: var(--text-2xl); }
  p { margin-top: var(--space-sm); color: var(--color-text-muted); }
  .action { display: inline-flex; align-items: center; justify-content: center; gap: 0.5rem; min-height: 3rem; margin-top: var(--space-lg); padding: 0 var(--space-lg); border: 0; border-radius: var(--radius-lg); background: var(--color-primary-strong); color: #fff; font-weight: 600; }
  .action:hover:not(:disabled) { background: var(--color-primary-strong-hover); }
  .action:disabled { opacity: 0.8; cursor: wait; }
`;

/** Shown to authenticated residents: this delivery only includes the admin panel. */
@Component({
  selector: 'cp-not-available-page',
  imports: [IconComponent, LogoMarkComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <main>
      <section class="card" aria-labelledby="title">
        <span class="mark"><cp-logo-mark /></span>
        <h1 id="title">Esta versión solo incluye el panel administrativo</h1>
        <p>
          Tu cuenta es válida, pero la aplicación para residentes todavía no está disponible aquí. Cierra sesión para
          ingresar con otra cuenta.
        </p>
        <button type="button" class="action" (click)="logout()">
          <cp-icon name="log-out" /> Cerrar sesión
        </button>
      </section>
    </main>
  `,
  styles: SCREEN_STYLES,
})
export class NotAvailablePage {
  private readonly session = inject(SessionService);

  protected logout(): void {
    this.session.logout();
  }
}

/** The stored session could not be verified because the server was unreachable. */
@Component({
  selector: 'cp-connection-page',
  imports: [IconComponent, LogoMarkComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <main>
      <section class="card" role="alert" aria-labelledby="title">
        <span class="mark"><cp-logo-mark /></span>
        <h1 id="title">No pudimos conectar con el servidor</h1>
        <p>Tu sesión se conserva. Comprueba tu conexión e inténtalo de nuevo.</p>
        <button type="button" class="action" (click)="retry()" [disabled]="retrying()">
          <cp-icon name="refresh" /> {{ retrying() ? 'Conectando…' : 'Reintentar' }}
        </button>
      </section>
    </main>
  `,
  styles: SCREEN_STYLES,
})
export class ConnectionPage {
  private readonly session = inject(SessionService);
  private readonly router = inject(Router);
  protected readonly retrying = signal(false);

  protected async retry(): Promise<void> {
    this.retrying.set(true);
    await this.session.retryRestore();
    this.retrying.set(false);
    // Guards decide where the user belongs now (panel, login or this page again).
    await this.router.navigateByUrl('/');
  }
}
