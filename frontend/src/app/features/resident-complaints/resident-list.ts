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
import { ActivatedRoute, Router, RouterLink } from '@angular/router';
import { map, take } from 'rxjs';
import { SessionIdentity } from '../../core/auth/session-identity';
import { SessionService } from '../../core/auth/session.service';
import { describeFailure } from '../../core/graphql/failure';
import { formatInstantDate } from '../../core/period/calendar-date';
import { COMPLAINT_STATUSES } from '../../shared/model/complaint-types';
import {
  CategoryChipComponent,
  StatusChipComponent,
  SupportsChipComponent,
  statusLabel,
} from '../../shared/ui/chips';
import { IconComponent } from '../../shared/ui/icon';
import { StateMessageComponent } from '../../shared/ui/state-message';
import { ResidentApi, ResidentCategory, ResidentPage } from './resident-api';
import { ResidentSanction } from './resident-sanction';

const PAGE_SIZE = 6;
type ListState =
  | { kind: 'loading' | 'error' | 'forbidden' | 'invalid-pagination' }
  | { kind: 'ready'; page: ResidentPage };

@Component({
  selector: 'cp-resident-list-page',
  imports: [
    RouterLink,
    IconComponent,
    CategoryChipComponent,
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
  protected readonly state = signal<ListState>({ kind: 'loading' });

  protected readonly query = toSignal(
    this.route.queryParamMap.pipe(
      map((params) => {
        const single = (key: string): string | undefined =>
          params.getAll(key).length === 1 ? params.get(key) || undefined : undefined;
        const category = single('category');
        const rawStatus = single('status');
        const status = COMPLAINT_STATUSES.find((value) => value.toLowerCase() === rawStatus);
        const after = single('after');
        const before = single('before');
        return {
          category,
          status,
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
        a.after === b.after &&
        a.before === b.before,
    },
  );

  protected readonly filterParams = computed(() => ({
    category: this.query().category,
    status: this.query().status?.toLowerCase(),
  }));
  protected readonly categoryMissing = computed(() => {
    const id = this.query().category;
    return id !== undefined && !this.categories().some((category) => category.id === id);
  });

  constructor() {
    effect((onCleanup) => {
      const user = this.session.user();
      const epoch = this.identity.epoch;
      const query = this.query();
      const revision = this.reloadList();
      this.state.set({ kind: 'loading' });
      if (user?.role !== 'resident') return;

      const current = () =>
        this.identity.epoch === epoch &&
        this.session.user() === user &&
        this.query() === query &&
        this.reloadList() === revision;
      const page = query.before
        ? { last: PAGE_SIZE, before: query.before }
        : { first: PAGE_SIZE, ...(query.after ? { after: query.after } : {}) };
      const request = untracked(() =>
        this.api
          .list({
            ...(query.category ? { categoryId: query.category } : {}),
            ...(query.status ? { status: query.status } : {}),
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
              this.state.set({ kind: 'ready', page: { ...complaints, nodes } });
            },
            error: (error: unknown) => {
              if (!current()) return;
              const kind = describeFailure(error);
              this.state.set({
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

  protected filter(key: 'category' | 'status', event: Event): void {
    if (event.target instanceof HTMLSelectElement) {
      void this.router.navigate([], {
        relativeTo: this.route,
        queryParams: { ...this.filterParams(), [key]: event.target.value || undefined },
      });
    }
  }

  protected resetPage(): void {
    void this.router.navigate([], { relativeTo: this.route, queryParams: this.filterParams() });
  }
}
