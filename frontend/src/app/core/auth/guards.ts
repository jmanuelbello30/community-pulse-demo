import { inject } from '@angular/core';
import { CanActivateFn, Router, UrlTree } from '@angular/router';
import { SessionService } from './session.service';

/**
 * Guards only organize navigation; Rails still authorizes every operation.
 * Each guard waits for the stored session to be checked, so no panel is rendered
 * before the session and role are known.
 */

/** Admin area: administrators only. */
export const adminGuard: CanActivateFn = async (): Promise<boolean | UrlTree> => {
  const session = inject(SessionService);
  const router = inject(Router);
  await session.ensureRestored();
  const state = session.state();
  switch (state.status) {
    case 'authenticated':
      return state.user.role === 'admin' ? true : router.createUrlTree(['/sin-acceso']);
    case 'unavailable':
      return router.createUrlTree(['/sin-conexion']);
    default:
      return router.createUrlTree(['/ingresar']);
  }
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

/** Screen shown to residents (this delivery only includes the admin panel). */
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
