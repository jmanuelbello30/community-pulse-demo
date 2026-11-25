import { inject } from '@angular/core';
import { CanActivateFn, RedirectFunction, Router, UrlTree } from '@angular/router';
import { UserRole } from './auth-api';
import { SessionService } from './session.service';

/**
 * Guards only organize navigation; Rails still authorizes every operation.
 * Each guard waits for the stored session to be checked, so no panel is rendered
 * before the session and role are known.
 */

const requireRole = (role: UserRole): CanActivateFn => async (): Promise<boolean | UrlTree> => {
  const session = inject(SessionService);
  const router = inject(Router);
  await session.ensureRestored();
  const state = session.state();
  switch (state.status) {
    case 'authenticated':
      return state.user.role === role ? true : router.createUrlTree(['/sin-acceso']);
    case 'unavailable':
      return router.createUrlTree(['/sin-conexion']);
    default:
      return router.createUrlTree(['/ingresar']);
  }
};

export const adminGuard = requireRole('admin');
export const residentGuard = requireRole('resident');

export const homeRedirect: RedirectFunction = async () => {
  const session = inject(SessionService);
  const router = inject(Router);
  await session.ensureRestored();
  const state = session.state();
  if (state.status === 'authenticated') {
    return router.parseUrl(state.user.role === 'resident' ? '/residente/reclamos' : '/resumen');
  }
  return router.parseUrl(state.status === 'unavailable' ? '/sin-conexion' : '/ingresar');
};

/** Login page: only without a valid session. */
export const guestGuard: CanActivateFn = async (): Promise<boolean | UrlTree> => {
  const session = inject(SessionService);
  const router = inject(Router);
  await session.ensureRestored();
  const state = session.state();
  switch (state.status) {
    case 'authenticated':
      return router.createUrlTree(['/']);
    case 'unavailable':
      return router.createUrlTree(['/sin-conexion']);
    default:
      return true;
  }
};

/** The requested area does not match the current role. */
export const authenticatedGuard: CanActivateFn = async (): Promise<boolean | UrlTree> => {
  const session = inject(SessionService);
  const router = inject(Router);
  await session.ensureRestored();
  const state = session.state();
  switch (state.status) {
    case 'authenticated':
      return true;
    case 'unavailable':
      return router.createUrlTree(['/sin-conexion']);
    default:
      return router.createUrlTree(['/ingresar']);
  }
};

/** Connection-problem screen: only while the session could not be verified. */
export const unavailableGuard: CanActivateFn = async (): Promise<boolean | UrlTree> => {
  const session = inject(SessionService);
  const router = inject(Router);
  await session.ensureRestored();
  return session.state().status === 'unavailable' ? true : router.createUrlTree(['/']);
};
