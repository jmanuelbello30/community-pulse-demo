import { Injectable } from '@angular/core';

const STORAGE_KEY = 'community-pulse.session-token';

/**
 * Keeps the bearer token in sessionStorage (per tab, cleared when the tab closes).
 * Storage can be unavailable or throw (private windows, blocked site data), so the
 * token also lives in memory and the app keeps working for the current page.
 * Only the token is stored; never the password.
 */
@Injectable({ providedIn: 'root' })
export class TokenStore {
  private memory: string | null = null;

  read(): string | null {
    try {
      const stored = sessionStorage.getItem(STORAGE_KEY);
      if (stored !== null && stored !== '') {
        return stored;
      }
    } catch {
      // Storage is unavailable: fall back to memory.
    }
    return this.memory;
  }

  write(token: string): void {
    this.memory = token;
    try {
      sessionStorage.setItem(STORAGE_KEY, token);
    } catch {
      // Memory copy is enough for this page.
    }
  }

  clear(): void {
    this.memory = null;
    try {
      sessionStorage.removeItem(STORAGE_KEY);
    } catch {
      // Nothing else to clear.
    }
  }
}
