import { HttpInterceptorFn, HttpResponse } from '@angular/common/http';
import { inject } from '@angular/core';
import { tap } from 'rxjs';
import { SessionIdentity } from '../auth/session-identity';
import { isObject } from './decode';
import { AUTH_MODE, GRAPHQL_ENDPOINT } from './graphql-client';

function hasUnauthenticatedError(body: unknown): boolean {
  if (!isObject(body) || !Array.isArray(body['errors'])) {
    return false;
  }
  const errors: readonly unknown[] = body['errors'];
  return errors.some((error) => {
    if (!isObject(error)) {
      return false;
    }
    const extensions = error['extensions'];
    return isObject(extensions) && extensions['code'] === 'UNAUTHENTICATED';
  });
}

/**
 * Adds the bearer token, and only to our own GraphQL endpoint. When the API
 * answers UNAUTHENTICATED it ends the session the request was sent with: the
 * epoch is checked first, so a late rejection of session A cannot close session B.
 */
export const authInterceptor: HttpInterceptorFn = (request, next) => {
  const isApiRequest = request.url === GRAPHQL_ENDPOINT;
  if (!isApiRequest) {
    return next(request);
  }

  const mode = request.context.get(AUTH_MODE);
  const token = mode.kind === 'public' ? null : mode.token;
  const outgoing =
    token === null ? request : request.clone({ setHeaders: { Authorization: `Bearer ${token}` } });

  if (mode.kind !== 'session') {
    return next(outgoing);
  }

  const identity = inject(SessionIdentity);
  return next(outgoing).pipe(
    tap((event) => {
      if (event instanceof HttpResponse && hasUnauthenticatedError(event.body)) {
        identity.expire(mode.epoch);
      }
    }),
  );
};
