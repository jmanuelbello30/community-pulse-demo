import { Injectable, inject, signal } from '@angular/core';
import { CanDeactivateFn, Router } from '@angular/router';
import { isObject } from '../../core/graphql/decode';

/** Something that can hold unsaved input or an operation still waiting for the server. */
export interface UnsavedSource {
  hasDraft(): boolean;
  isPending(): boolean;
}

export type LeavePrompt = 'draft' | 'pending';

/** Navigation state that marks a programmatic correction of the URL (no prompt). */
export const SKIP_UNSAVED_CHECK = { skipUnsavedCheck: true } as const;

/**
 * Single place that decides whether leaving the current complaint (another
 * complaint, other filters, another page or another screen) needs a confirmation.
 * The router guard asks it for every navigation, including those that reuse the
 * same component, and the management page renders the question.
 */
@Injectable({ providedIn: 'root' })
export class UnsavedWork {
  private source: UnsavedSource | null = null;
  private resolver: ((leave: boolean) => void) | null = null;
  private waiting: Promise<boolean> | null = null;

  readonly prompt = signal<LeavePrompt | null>(null);

  attach(source: UnsavedSource): void {
    this.source = source;
  }

  detach(source: UnsavedSource): void {
    if (this.source === source) {
      this.source = null;
      this.answer(true);
    }
  }

  /** True while there is input to lose or a submission whose result would be lost. */
  needsConfirmation(): boolean {
    return this.source !== null && (this.source.isPending() || this.source.hasDraft());
  }

  confirmLeave(): Promise<boolean> {
    if (!this.needsConfirmation()) {
      return Promise.resolve(true);
    }
    if (this.waiting !== null) {
      return this.waiting;
    }
    this.prompt.set(this.source?.isPending() ? 'pending' : 'draft');
    this.waiting = new Promise<boolean>((resolve) => {
      this.resolver = resolve;
    });
    return this.waiting;
  }

  answer(leave: boolean): void {
    const resolve = this.resolver;
    this.resolver = null;
    this.waiting = null;
    this.prompt.set(null);
    resolve?.(leave);
  }
}

/**
 * Guard for the complaint detail route. With `runGuardsAndResolvers: 'always'` the
 * router also runs it when the same component stays but the id, filters or page change.
 */
export const unsavedWorkGuard: CanDeactivateFn<unknown> = () => {
  const router = inject(Router);
  const state: unknown = router.currentNavigation()?.extras.state;
  if (isObject(state) && state['skipUnsavedCheck'] === true) {
    return true;
  }
  return inject(UnsavedWork).confirmLeave();
};
