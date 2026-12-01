import { Injectable, inject, signal } from '@angular/core';
import { Subject } from 'rxjs';
import { TokenStore } from './token-store';

export interface IdentitySnapshot {
  readonly token: string | null;
  readonly epoch: number;
}

/**
 * Low-level holder of "which session is current". The epoch grows every time the
 * token is established, cleared or expired, so a request can later tell whether the
 * session it was sent with is still the current one. It has no dependencies on the
 * HTTP layer, which lets the GraphQL client and the interceptor use it safely.
 */
@Injectable({ providedIn: 'root' })
export class SessionIdentity {
  private readonly store = inject(TokenStore);
  private token: string | null = this.store.read();
  private readonly currentEpoch = signal(0);

  /** Emits when the server rejected the current session (UNAUTHENTICATED). */
  readonly expired$ = new Subject<void>();

  get epoch(): number {
    return this.currentEpoch();
  }

  snapshot(): IdentitySnapshot {
    return { token: this.token, epoch: this.epoch };
  }

  establish(token: string): number {
    this.token = token;
    this.store.write(token);
    this.currentEpoch.update((epoch) => epoch + 1);
    return this.epoch;
  }

  clear(): number {
    this.token = null;
    this.store.clear();
    this.currentEpoch.update((epoch) => epoch + 1);
    return this.epoch;
  }

  /**
   * Ends the session only when `epochAtRequest` is still current. A late rejection
   * that belongs to session A can therefore never close session B.
   */
  expire(epochAtRequest: number): boolean {
    if (epochAtRequest !== this.epoch || this.token === null) {
      return false;
    }
    this.clear();
    this.expired$.next();
    return true;
  }
}
