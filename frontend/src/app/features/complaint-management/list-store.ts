import { Injectable, OnDestroy, inject, signal } from '@angular/core';
import { Observable, Subscription, map, of, switchMap, tap } from 'rxjs';
import { FailureKind, describeFailure } from '../../core/graphql/failure';
import { CategoryRef } from '../../shared/model/complaint-types';
import { ComplaintPage, ManagementApi } from './management-api';
import { FIRST_PAGE, ListQuery, sameQuery } from './management-query';

/** Why the page shown is not exactly the one the URL asked for. */
export type ListNotice = 'page-moved' | 'category-unknown';

export type ListState =
  | { readonly kind: 'loading' }
  | {
      readonly kind: 'ready';
      readonly page: ComplaintPage;
      /** The query that produced `page`; it differs from the URL after a recovery. */
      readonly effective: ListQuery;
      readonly notice: ListNotice | null;
    }
  | { readonly kind: 'error'; readonly failure: FailureKind };

interface Loaded {
  readonly page: ComplaintPage;
  readonly effective: ListQuery;
}

/**
 * Plans the requests for one query. Cursors are positional, so after complaints
 * leave the list a cursor can point past the end and answer an empty page. The
 * plan then falls back, at most twice and in a fixed order, to the closest page
 * that can exist: `before` the same position, then the first page. Filters are
 * never touched. The plan always ends, so there are no loops.
 */
export function planRecovery(query: ListQuery): readonly ListQuery[] {
  switch (query.page.kind) {
    case 'first':
      return [query];
    case 'after':
      return [query, { ...query, page: { kind: 'before', cursor: query.page.cursor } }, { ...query, page: FIRST_PAGE }];
    case 'before':
      return [query, { ...query, page: FIRST_PAGE }];
  }
}

/**
 * Loads one page of the administrative list at a time. A newer request cancels
 * the previous one and a late answer is ignored, so an old filter or page can
 * never replace the current one.
 */
@Injectable()
export class ManagementListStore implements OnDestroy {
  private readonly api = inject(ManagementApi);
  private subscription: Subscription | null = null;
  private requestId = 0;
  private requested: ListQuery | null = null;
  private loaded: ListQuery | null = null;

  private readonly stateSignal = signal<ListState>({ kind: 'loading' });
  readonly state = this.stateSignal.asReadonly();

  private readonly categoriesSignal = signal<readonly CategoryRef[]>([]);
  readonly categories = this.categoriesSignal.asReadonly();
  private catalogLoaded = false;

  /** Shows `query` unless it is what is already shown or being loaded. */
  show(query: ListQuery): void {
    const known = this.requested !== null && sameQuery(query, this.requested);
    const shown = this.loaded !== null && sameQuery(query, this.loaded);
    if (known || shown) {
      this.requested = query;
      return;
    }
    this.start(query, true);
  }

  /** Loads the current page again, keeping what is shown until the answer arrives. */
  refresh(): void {
    if (this.requested !== null) {
      this.start(this.requested, false);
    }
  }

  retry(): void {
    if (this.requested !== null) {
      this.start(this.requested, true);
    }
  }

  private start(query: ListQuery, clear: boolean): void {
    this.subscription?.unsubscribe();
    const requestId = ++this.requestId;
    this.requested = query;
    this.loaded = null;
    if (clear) {
      this.stateSignal.set({ kind: 'loading' });
    }

    this.subscription = this.catalog()
      .pipe(
        switchMap((categories) => {
          const unknown = query.category !== null && !categories.some((category) => category.id === query.category);
          // A category that does not exist is dropped explicitly (and announced), together with the cursor.
          const usable: ListQuery = unknown ? { ...query, category: null, page: FIRST_PAGE } : query;
          return this.load(planRecovery(usable), 0).pipe(map((loaded) => ({ loaded, unknown })));
        }),
      )
      .subscribe({
        next: ({ loaded, unknown }) => {
          if (requestId !== this.requestId) {
            return;
          }
          this.loaded = loaded.effective;
          const notice: ListNotice | null = unknown
            ? 'category-unknown'
            : sameQuery(loaded.effective, query)
              ? null
              : 'page-moved';
          this.stateSignal.set({ kind: 'ready', page: loaded.page, effective: loaded.effective, notice });
        },
        error: (error: unknown) => {
          if (requestId === this.requestId) {
            this.stateSignal.set({ kind: 'error', failure: describeFailure(error) });
          }
        },
      });
  }

  private catalog(): Observable<readonly CategoryRef[]> {
    if (this.catalogLoaded) {
      return of(this.categoriesSignal());
    }
    return this.api.categories().pipe(
      tap((categories) => {
        this.catalogLoaded = true;
        this.categoriesSignal.set(categories);
      }),
    );
  }

  private load(plan: readonly ListQuery[], index: number): Observable<Loaded> {
    const query = plan[index];
    if (query === undefined) {
      throw new Error('Empty recovery plan');
    }
    const isLast = index === plan.length - 1;
    return this.api.list(query).pipe(
      switchMap((page) =>
        page.items.length > 0 || isLast ? of({ page, effective: query }) : this.load(plan, index + 1),
      ),
    );
  }

  ngOnDestroy(): void {
    this.requestId++;
    this.subscription?.unsubscribe();
  }
}

