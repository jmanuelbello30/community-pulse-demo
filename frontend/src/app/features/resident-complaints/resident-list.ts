import {
  ChangeDetectionStrategy,
  Component,
  computed,
  effect,
  inject,
  signal,
  untracked,
} from '@angular/core';
import { toSignal } from '@angular/core/rxjs-interop';
import { FormControl, FormGroup, ReactiveFormsModule } from '@angular/forms';
import { ActivatedRoute, Router, RouterLink } from '@angular/router';
import { map, take } from 'rxjs';
import { SessionIdentity } from '../../core/auth/session-identity';
import { SessionService } from '../../core/auth/session.service';
import { describeFailure } from '../../core/graphql/failure';
import { formatInstantDate } from '../../core/period/calendar-date';
import { COMPLAINT_STATUSES } from '../../shared/model/complaint-types';
import {
  CategoryChipComponent,
  ReportedComplaintChipComponent,
  StatusChipComponent,
  SupportsChipComponent,
  statusLabel,
} from '../../shared/ui/chips';
import { IconComponent } from '../../shared/ui/icon';
import { StateMessageComponent } from '../../shared/ui/state-message';
import { ResidentApi, ResidentCategory, ResidentListConnection } from './resident-api';
import { ResidentSanction } from './resident-sanction';

const PAGE_SIZE = 6;
const MAX_GRAPHQL_INT = 2_147_483_647;

function parsePage(values: string[]): number | 'invalid' | undefined {
  const [raw] = values;
  if (raw === undefined) return undefined;
  const page = Number(raw);
  return values.length === 1 && /^\d+$/.test(raw) && page >= 1 && page <= MAX_GRAPHQL_INT
    ? page
    : 'invalid';
}

function pageItems(current: number, count: number): (number | 'gap-before' | 'gap-after')[] {
  if (count <= 4) return Array.from({ length: count }, (_, index) => index + 1);
  const middle = Math.max(2, Math.min(current, count - 1));
  return [
    1,
    ...(middle > 2 ? ['gap-before' as const] : []),
    middle,
    ...(middle < count - 1 ? ['gap-after' as const] : []),
    count,
  ];
}

type ListState =
  | { kind: 'loading' | 'error' | 'forbidden' | 'invalid-pagination' }
  | { kind: 'ready'; page: ResidentListConnection };

@Component({
  selector: 'cp-resident-list-page',
  imports: [
    ReactiveFormsModule,
    RouterLink,
    IconComponent,
    CategoryChipComponent,
    ReportedComplaintChipComponent,
    StatusChipComponent,
    SupportsChipComponent,
    StateMessageComponent,
  ],
  changeDetection: ChangeDetectionStrategy.OnPush,
  templateUrl: './resident-list.html',
  styleUrl: './resident-list.scss',
})
export class ResidentListPage {
  private readonly api = inject(ResidentApi);
  private readonly session = inject(SessionService);
  private readonly identity = inject(SessionIdentity);
  private readonly router = inject(Router);
  private readonly route = inject(ActivatedRoute);
  private readonly reloadList = signal(0);
  private readonly reloadCategories = signal(0);
  protected readonly sanction = inject(ResidentSanction);
  protected readonly statuses = COMPLAINT_STATUSES;
  protected readonly label = statusLabel;
  protected readonly date = formatInstantDate;
  protected readonly categoryState = signal<'loading' | 'ready' | 'error'>('loading');
  protected readonly categories = signal<readonly ResidentCategory[]>([]);
  private readonly result = signal<ListState>({ kind: 'loading' });
  private readonly listScope = signal<(() => boolean) | null>(null);
  protected readonly state = computed<ListState>(() =>
    this.listScope()?.() ? this.result() : { kind: 'loading' },
  );
  protected readonly searchForm = new FormGroup({
    search: new FormControl('', { nonNullable: true }),
  });
  protected readonly categoryControl = new FormControl('', { nonNullable: true });
  protected readonly statusControl = new FormControl('', { nonNullable: true });

  protected readonly query = toSignal(
    this.route.queryParamMap.pipe(
      map((params) => {
        const single = (key: string): string | undefined =>
          params.getAll(key).length === 1 ? params.get(key) || undefined : undefined;
        const category = single('category');
        const rawStatus = single('status');
        const status = COMPLAINT_STATUSES.find((value) => value.toLowerCase() === rawStatus);
        const page = parsePage(params.getAll('page'));
        const after = page === undefined ? single('after') : undefined;
        const before = page === undefined ? single('before') : undefined;
        return {
          category,
          status,
          search: single('q')?.trim() || undefined,
          page,
          after: before ? undefined : after,
          before: after ? undefined : before,
        };
      }),
    ),
    {
      requireSync: true,
      equal: (a, b) =>
        a.category === b.category &&
        a.status === b.status &&
        a.search === b.search &&
        a.page === b.page &&
        a.after === b.after &&
        a.before === b.before,
    },
  );

  private readonly appliedSearch = computed(() => this.query().search ?? '');
  protected readonly hasFilters = computed(() => {
    const { search, category, status } = this.query();
    return !!(search || category || status);
  });
  protected readonly filterParams = computed(() => ({
    category: this.query().category,
    status: this.query().status?.toLowerCase(),
    q: this.query().search,
  }));
  protected readonly isPastFirstPage = computed(() => {
    const { page, after, before } = this.query();
    return !!(after || before || (typeof page === 'number' && page > 1));
  });
  protected readonly pageSummary = computed(() => {
    const view = this.state();
    if (view.kind !== 'ready') return null;
    const { totalCount, rangeStart, rangeEnd } = view.page;
    if (totalCount <= 0 || rangeStart === null || rangeEnd === null) return null;
    const pageCount = Math.ceil(totalCount / PAGE_SIZE);
    const currentPage = Math.ceil(rangeStart / PAGE_SIZE);
    return {
      currentPage,
      pageCount,
      items: pageItems(currentPage, pageCount),
      totalCount,
      rangeStart,
      rangeEnd,
    };
  });
  protected readonly categoryMissing = computed(() => {
    const id = this.query().category;
    return id !== undefined && !this.categories().some((category) => category.id === id);
  });

  constructor() {
    effect(() => this.searchForm.controls.search.setValue(this.appliedSearch()));
    effect(() => {
      const { category, status } = this.query();
      this.categoryControl.setValue(category ?? '');
      this.statusControl.setValue(status?.toLowerCase() ?? '');
    });

    effect((onCleanup) => {
      const user = this.session.user();
      const epoch = this.identity.epoch;
      const query = this.query();
      const revision = this.reloadList();
      const current = () =>
        this.identity.epoch === epoch &&
        this.session.user() === user &&
        this.query() === query &&
        this.reloadList() === revision;
      this.result.set({ kind: 'loading' });
      this.listScope.set(current);
      if (user?.role !== 'resident') return;
      if (query.page === 'invalid') {
        this.result.set({ kind: 'invalid-pagination' });
        return;
      }
      const page = query.page !== undefined
        ? { page: query.page, first: PAGE_SIZE }
        : query.before
          ? { last: PAGE_SIZE, before: query.before }
          : { first: PAGE_SIZE, ...(query.after ? { after: query.after } : {}) };
      const request = untracked(() =>
        this.api
          .list({
            ...(query.category ? { categoryId: query.category } : {}),
            ...(query.status ? { status: query.status } : {}),
            ...(query.search ? { search: query.search } : {}),
            ...page,
          })
          .pipe(take(1))
          .subscribe({
            next: (complaints) => {
              if (!current()) return;
              const seen = new Set<string>();
              const nodes = complaints.nodes.filter(({ id }) => {
                if (seen.has(id)) return false;
                seen.add(id);
                return true;
              });
              this.result.set({ kind: 'ready', page: { ...complaints, nodes } });
            },
            error: (error: unknown) => {
              if (!current()) return;
              const kind = describeFailure(error);
              this.result.set({
                kind: kind === 'invalid-pagination' || kind === 'forbidden' ? kind : 'error',
              });
            },
          }),
      );
      onCleanup(() => request.unsubscribe());
    });

    effect((onCleanup) => {
      const user = this.session.user();
      const epoch = this.identity.epoch;
      const revision = this.reloadCategories();
      this.categoryState.set('loading');
      this.categories.set([]);
      if (user?.role !== 'resident') return;

      const current = () =>
        this.identity.epoch === epoch &&
        this.session.user() === user &&
        this.reloadCategories() === revision;
      const request = untracked(() =>
        this.api
          .categories()
          .pipe(take(1))
          .subscribe({
            next: (categories) => {
              if (current()) {
                this.categories.set(categories);
                this.categoryState.set('ready');
              }
            },
            error: () => {
              if (current()) this.categoryState.set('error');
            },
          }),
      );
      onCleanup(() => request.unsubscribe());
    });
  }

  protected retryList(): void {
    this.reloadList.update((value) => value + 1);
  }
  protected retryCategories(): void {
    this.reloadCategories.update((value) => value + 1);
  }

  protected search(): void {
    const control = this.searchForm.controls.search;
    const q = control.value.trim();
    control.setValue(q);
    void this.router.navigate([], {
      relativeTo: this.route,
      queryParams: { ...this.filterParams(), q: q || undefined },
    });
  }

  protected filter(key: 'category' | 'status', event: Event): void {
    if (event.target instanceof HTMLSelectElement) {
      void this.router.navigate([], {
        relativeTo: this.route,
        queryParams: { ...this.filterParams(), [key]: event.target.value || undefined },
      });
    }
  }

  protected async clearFilters(searchInput: HTMLInputElement): Promise<void> {
    const epoch = this.identity.epoch;
    const cleared = await this.router.navigate([], {
      relativeTo: this.route,
      queryParamsHandling: 'merge',
      queryParams: { q: null, category: null, status: null, before: null, after: null, page: null },
    }).catch(() => false);
    if (!cleared || this.identity.epoch !== epoch || this.hasFilters() || !searchInput.isConnected) return;
    this.searchForm.reset();
    this.categoryControl.reset();
    this.statusControl.reset();
    searchInput.focus();
  }

  protected focusResults(event: MouseEvent, results: HTMLElement): void {
    if (event.button === 0 && !event.ctrlKey && !event.metaKey && !event.shiftKey && !event.altKey) {
      results.focus();
    }
  }

  protected resetPage(results: HTMLElement): void {
    results.focus();
    if (!this.isPastFirstPage() && this.query().page === undefined) {
      this.retryList();
      return;
    }
    void this.router.navigate([], {
      relativeTo: this.route,
      queryParams: this.filterParams(),
      replaceUrl: true,
    });
  }
}
