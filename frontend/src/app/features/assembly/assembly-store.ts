import { Injectable, OnDestroy, inject, signal } from '@angular/core';
import { Subscription } from 'rxjs';
import { FailureKind, describeFailure } from '../../core/graphql/failure';
import { todayInReportZone } from '../../core/period/calendar-date';
import { DateRange } from '../../core/period/period';
import { AssemblyApi } from './assembly-api';
import { toAssemblyView } from './assembly-mapper';
import { AssemblyView } from './assembly-model';

export type AssemblyState =
  | { readonly kind: 'loading' }
  | { readonly kind: 'ready'; readonly view: AssemblyView }
  | { readonly kind: 'error'; readonly failure: FailureKind };

/**
 * Loads one period at a time. A new load cancels the previous request and a late answer is
 * ignored, so the report on screen (and the one that gets printed) always has the period,
 * the generation instant and the figures of one single response. While loading, the previous
 * report is dropped instead of being shown under a new header.
 */
@Injectable()
export class AssemblyStore implements OnDestroy {
  private readonly api = inject(AssemblyApi);
  private subscription: Subscription | null = null;
  private requestId = 0;

  private readonly stateSignal = signal<AssemblyState>({ kind: 'loading' });
  readonly state = this.stateSignal.asReadonly();

  load(range: DateRange): void {
    this.subscription?.unsubscribe();
    const requestId = ++this.requestId;
    this.stateSignal.set({ kind: 'loading' });
    this.subscription = this.api.fetch(range).subscribe({
      next: (response) => {
        if (requestId === this.requestId) {
          this.stateSignal.set({ kind: 'ready', view: toAssemblyView(response, todayInReportZone()) });
        }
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
