import { ChangeDetectionStrategy, Component, effect, inject } from '@angular/core';
import { Router, RouterOutlet } from '@angular/router';
import { SessionService } from './core/auth/session.service';

@Component({
  selector: 'app-root',
  imports: [RouterOutlet],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    @if (session.state().status === 'unknown') {
      <div class="splash" role="status">
        <span class="visually-hidden">Comprobando tu sesión…</span>
      </div>
    }
    <router-outlet />
  `,
  styles: `
    .splash {
      position: fixed;
      inset: 0;
      z-index: 200;
      background: var(--color-canvas);
    }
  `,
})
export class App {
  protected readonly session = inject(SessionService);
  private readonly router = inject(Router);

  constructor() {
    // When the session ends while the user is inside the app (logout, expiry), go to the login.
    effect(() => {
      const state = this.session.state();
      if (state.status === 'anonymous' && !this.router.url.startsWith('/ingresar')) {
        void this.router.navigateByUrl('/ingresar');
      }
    });
  }
}
