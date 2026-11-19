import { Injectable, OnDestroy, inject, signal } from '@angular/core';
import { Subscription } from 'rxjs';
import { FailureKind, describeFailure } from '../../core/graphql/failure';
import { formatRange, DateRange } from '../../core/period/period';
import { parseIsoDate } from '../../core/period/calendar-date';
import { SummaryApi } from './summary-api';
import { toSummaryView } from './summary-mapper';
import { SummaryView } from './summary-model';

export type SummaryState =
  | { readonly kind: 'loading' }
  | { readonly kind: 'ready'; readonly view: SummaryView }
  | { readonly kind: 'error'; readonly failure: FailureKind };

/**
 * Loads one period at a time. Starting a new load cancels the previous request, so
 * a slow answer for an older period can never replace the figures of the current
 * one, and figures of two periods are never shown together: while loading, the
 * previous figures are dropped.
 */
@Injectable()
export class SummaryStore implements OnDestroy {
  private readonly api = inject(SummaryApi);
  private subscription: Subscription | null = null;
  private requestId = 0;

  private readonly stateSignal = signal<SummaryState>({ kind: 'loading' });
  readonly state = this.stateSignal.asReadonly();

  load(range: DateRange): void {
    this.subscription?.unsubscribe();
    const requestId = ++this.requestId;
    this.stateSignal.set({ kind: 'loading' });
    this.subscription = this.api.fetch(range).subscribe({
      next: (response) => {
        if (requestId !== this.requestId) {
          return;
        }
        const from = parseIsoDate(response.period.from);
        const to = parseIsoDate(response.period.to);
        const label = from !== null && to !== null ? formatRange({ from, to }) : '';
        this.stateSignal.set({ kind: 'ready', view: toSummaryView(response, label) });
      },
      error: (error: unknown) => {
        if (requestId === this.requestId) {
          this.stateSignal.set({ kind: 'error', failure: describeFailure(error) });
        }
      },
    });
  }

  ngOnDestroy(): void {
    this.requestId++;
    this.subscription?.unsubscribe();
  }
}
