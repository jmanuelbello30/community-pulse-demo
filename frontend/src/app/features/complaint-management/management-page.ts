import { Location } from '@angular/common';
import { ChangeDetectionStrategy, Component, computed, effect, inject, untracked } from '@angular/core';
import { takeUntilDestroyed, toSignal } from '@angular/core/rxjs-interop';
import { ActivatedRoute, NavigationEnd, Router, RouterLink, RouterOutlet } from '@angular/router';
import { filter, map, of, startWith, switchMap } from 'rxjs';
import { isObject } from '../../core/graphql/decode';
import { formatInstantDate } from '../../core/period/calendar-date';
import { COMPLAINT_STATUSES } from '../../shared/model/complaint-types';
import { CategoryChipComponent, StatusChipComponent, SupportsChipComponent, statusLabel } from '../../shared/ui/chips';
import { IconComponent } from '../../shared/ui/icon';
import { ModalComponent } from '../../shared/ui/modal';
import { StateMessageComponent } from '../../shared/ui/state-message';
import { ManagementListStore } from './list-store';
import { PageInfo } from './management-api';
import {
  DEFAULT_FILTERS,
  FIRST_PAGE,
  ListFilters,
  ListQuery,
  PageRequest,
  VISIBILITIES,
  hasActiveFilters,
  parseListQuery,
  sameQuery,
  statusFromParam,
  statusToParam,
  toQueryParams,
} from './management-query';
import { ManagementSync } from './management-sync';
import { SKIP_UNSAVED_CHECK, UnsavedWork } from './unsaved-work';

/** Where the 10A summary detail sent the user from, validated: only that screen is accepted. */
const SUMMARY_DETAIL_URL = /^\/resumen\/reclamos\/[A-Za-z0-9_-]+(\?[A-Za-z0-9=&%_.:-]*)?$/;

function returnTarget(state: unknown): string | null {
  if (!isObject(state)) {
    return null;
  }
  const target = state['returnTo'];
  return typeof target === 'string' && SUMMARY_DETAIL_URL.test(target) ? target : null;
}

@Component({
  selector: 'cp-management-page',
  imports: [
    RouterLink,
    RouterOutlet,
    IconComponent,
    ModalComponent,
    StateMessageComponent,
    CategoryChipComponent,
    StatusChipComponent,
    SupportsChipComponent,
  ],
  providers: [ManagementListStore],
  changeDetection: ChangeDetectionStrategy.OnPush,
  templateUrl: './management-page.html',
  styleUrl: './management-page.scss',
  host: { '(window:beforeunload)': 'warnBeforeUnload($event)' },
})
export class ManagementPage {
  protected readonly store = inject(ManagementListStore);
  protected readonly work = inject(UnsavedWork);
  private readonly router = inject(Router);
  private readonly route = inject(ActivatedRoute);
  private readonly sync = inject(ManagementSync);

  protected readonly statuses = COMPLAINT_STATUSES;
  protected readonly visibilities = VISIBILITIES;
  protected readonly statusLabel = statusLabel;
  protected readonly statusValue = statusToParam;

  /** Set once, when arriving from the summary detail: where "Volver" goes. */
  protected readonly returnTo = returnTarget(inject(Location).getState());

  private readonly parsed = toSignal(this.route.queryParamMap.pipe(map(parseListQuery)), { requireSync: true });

  protected readonly selectedId = toSignal(
    this.router.events.pipe(
      filter((event) => event instanceof NavigationEnd),
      startWith(null),
      // The child route exists (with its params) as soon as it is created; its snapshot may not yet.
      switchMap(() => this.route.firstChild?.paramMap ?? of(null)),
      map((params) => params?.get('id') ?? null),
    ),
    { initialValue: null },
  );

  protected readonly urlIgnored = computed(() => this.parsed().ignored);

  /** Filters in effect: what the list shows once loaded, what the URL asks for before. */
  protected readonly filters = computed<ListFilters>(() => {
    const state = this.store.state();
    return state.kind === 'ready' ? state.effective : this.parsed().query;
  });
  protected readonly filtersActive = computed(() => hasActiveFilters(this.filters()));

  constructor() {
    effect(() => {
      const { query } = this.parsed();
      untracked(() => this.store.show(query));
    });

    // After a recovery (page moved, unknown category) the URL is corrected explicitly.
    effect(() => {
      const state = this.store.state();
      const requested = this.parsed().query;
      if (state.kind === 'ready' && !sameQuery(state.effective, requested)) {
        untracked(() => void this.navigate(state.effective, this.selectedId(), true));
      }
    });

    this.sync.changed$.pipe(takeUntilDestroyed()).subscribe(() => this.store.refresh());
  }

  protected date(isoDateTime: string): string {
    return formatInstantDate(isoDateTime);
  }

  protected onFilter(kind: 'category' | 'status' | 'visibility' | 'reports', event: Event): void {
    const target = event.target;
    if (!(target instanceof HTMLSelectElement)) {
      return;
    }
    const current = this.filters();
    const value = target.value;
    const next: ListFilters =
      kind === 'category'
        ? { ...current, category: value === '' ? null : value }
        : kind === 'status'
          ? { ...current, status: statusFromParam(value) }
          : kind === 'reports'
            ? { ...current, pendingReports: value === 'pending' }
            : { ...current, visibility: VISIBILITIES.find((option) => option === value) ?? DEFAULT_FILTERS.visibility };
    // New filters start on the first page and clear the selection.
    void this.navigate({ ...next, page: FIRST_PAGE }, null, false);
  }

  protected clearFilters(): void {
    void this.navigate({ ...DEFAULT_FILTERS, page: FIRST_PAGE }, null, false);
  }

  protected clearPage(): void {
    void this.navigate({ ...this.filters(), page: FIRST_PAGE }, this.selectedId(), false);
  }

  protected goTo(direction: 'previous' | 'next', info: PageInfo): void {
    const cursor = direction === 'next' ? info.endCursor : info.startCursor;
    if (cursor === null) {
      return;
    }
    const page: PageRequest = direction === 'next' ? { kind: 'after', cursor } : { kind: 'before', cursor };
    void this.navigate({ ...this.filters(), page }, this.selectedId(), false);
  }

  protected goBackToSummary(event: Event): void {
    if (this.returnTo !== null) {
      event.preventDefault();
      void this.router.navigateByUrl(this.returnTo);
    }
  }

  protected warnBeforeUnload(event: Event): void {
    if (this.work.needsConfirmation()) {
      event.preventDefault();
    }
  }

  private navigate(query: ListQuery, id: string | null, correction: boolean): Promise<boolean> {
    return this.router.navigate(id === null ? ['/reclamos'] : ['/reclamos', id], {
      queryParams: toQueryParams(query),
      replaceUrl: correction,
      state: correction ? SKIP_UNSAVED_CHECK : undefined,
    });
  }
}
