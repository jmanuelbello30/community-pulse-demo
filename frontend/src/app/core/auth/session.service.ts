import { Injectable, computed, inject, signal } from '@angular/core';
import { GraphqlOperationError } from '../graphql/errors';
import { AuthApi, SessionUser } from './auth-api';
import { SessionIdentity } from './session-identity';

export type SessionNotice = 'expired' | 'sign-out-unconfirmed';

export type SessionState =
  | { readonly status: 'unknown' }
  | { readonly status: 'authenticated'; readonly user: SessionUser }
  | { readonly status: 'anonymous'; readonly notice: SessionNotice | null }
  | { readonly status: 'unavailable' };

export type SignInOutcome = 'ok' | 'invalid-credentials' | 'connection' | 'stale';

/**
 * Application-level session: unknown (restoring), authenticated, anonymous
 * (no token, expired or signed out) or unavailable (network failed while restoring;
 * the token is kept). Only an explicit sign-out or UNAUTHENTICATED ends a session;
 * a network error never does.
 */
@Injectable({ providedIn: 'root' })
export class SessionService {
  private readonly api = inject(AuthApi);
  private readonly identity = inject(SessionIdentity);

  private readonly stateSignal = signal<SessionState>({ status: 'unknown' });
  private restoring: Promise<void> | null = null;
  private signInSequence = 0;

  readonly state = this.stateSignal.asReadonly();
  readonly user = computed<SessionUser | null>(() => {
    const state = this.stateSignal();
    return state.status === 'authenticated' ? state.user : null;
  });

  constructor() {
    this.identity.expired$.subscribe(() => {
      this.stateSignal.set({ status: 'anonymous', notice: 'expired' });
    });
  }

  /** Resolves once the stored session has been checked. Safe to call many times. */
  ensureRestored(): Promise<void> {
    if (this.stateSignal().status !== 'unknown') {
      return Promise.resolve();
    }
    this.restoring ??= this.restore().finally(() => {
      this.restoring = null;
    });
    return this.restoring;
  }

  /** Tries again after a network failure. The stored token is kept meanwhile. */
  retryRestore(): Promise<void> {
    this.stateSignal.set({ status: 'unknown' });
    return this.ensureRestored();
  }

  async signIn(email: string, password: string): Promise<SignInOutcome> {
    const sequence = ++this.signInSequence;
    const startEpoch = this.identity.epoch;
    const isStale = (): boolean =>
      sequence !== this.signInSequence || this.identity.epoch !== startEpoch;

    return new Promise<SignInOutcome>((resolve) => {
      this.api.signIn(email, password).subscribe({
        next: (result) => {
          if (isStale()) {
            // Another login or a logout happened meanwhile: do not install this session.
            this.revokeQuietly(result.token);
            resolve('stale');
            return;
          }
          this.identity.establish(result.token);
          this.stateSignal.set({ status: 'authenticated', user: result.user });
          resolve('ok');
        },
        error: (error: unknown) => {
          if (isStale()) {
            resolve('stale');
          } else if (error instanceof GraphqlOperationError && error.code === 'INVALID_CREDENTIALS') {
            resolve('invalid-credentials');
          } else {
            resolve('connection');
          }
        },
      });
    });
  }

  /**
   * Local data goes away immediately. The server-side revocation runs afterwards with
   * the token captured here, and its answer can never touch a later login.
   */
  logout(): void {
    const { token } = this.identity.snapshot();
    const epoch = this.identity.clear();
    this.signInSequence++;
    this.stateSignal.set({ status: 'anonymous', notice: null });
    if (token === null) {
      return;
    }
    this.api.signOut(token).subscribe({
      next: (revoked) => {
        if (!revoked) {
          this.noteUnconfirmedSignOut(epoch);
        }
      },
      error: (error: unknown) => {
        // UNAUTHENTICATED means the token was already invalid: nothing left to revoke.
        if (!(error instanceof GraphqlOperationError && error.code === 'UNAUTHENTICATED')) {
          this.noteUnconfirmedSignOut(epoch);
        }
      },
    });
  }

  clearNotice(): void {
    if (this.stateSignal().status === 'anonymous') {
      this.stateSignal.set({ status: 'anonymous', notice: null });
    }
  }

  private restore(): Promise<void> {
    const snapshot = this.identity.snapshot();
    if (snapshot.token === null) {
      this.stateSignal.set({ status: 'anonymous', notice: null });
      return Promise.resolve();
    }
    return new Promise<void>((resolve) => {
      this.api.me().subscribe({
        next: (user) => {
          if (this.identity.epoch === snapshot.epoch) {
            this.stateSignal.set({ status: 'authenticated', user });
          }
        },
        error: () => {
          // Not UNAUTHENTICATED (that is handled by the interceptor): keep the token.
          if (this.identity.epoch === snapshot.epoch) {
            this.stateSignal.set({ status: 'unavailable' });
          }
          resolve();
        },
        complete: () => {
          // A dropped (stale) answer completes silently; whoever changed the session
          // already set the state. This only guards against leaving it unknown.
          if (this.stateSignal().status === 'unknown') {
            this.stateSignal.set({ status: 'unavailable' });
          }
          resolve();
        },
      });
    });
  }

  private noteUnconfirmedSignOut(epoch: number): void {
    const state = this.stateSignal();
    if (this.identity.epoch === epoch && state.status === 'anonymous') {
      this.stateSignal.set({ status: 'anonymous', notice: 'sign-out-unconfirmed' });
    }
  }

  private revokeQuietly(token: string): void {
    this.api.signOut(token).subscribe({ error: () => undefined });
  }
}
