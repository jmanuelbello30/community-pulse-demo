import { provideHttpClient, withInterceptors } from '@angular/common/http';
import { HttpTestingController, TestRequest, provideHttpClientTesting } from '@angular/common/http/testing';
import { TestBed } from '@angular/core/testing';
import { authInterceptor } from '../../core/graphql/auth.interceptor';
import {
  expectOperation,
  pending,
  replyData,
  replyError,
  replyNetworkFailure,
  variablesOf,
} from '../../../testing/graphql-testing';
import { category, listData, listNode } from '../../../testing/management-fixtures';
import { ManagementListStore, ListState, planRecovery } from './list-store';
import { DEFAULT_FILTERS, FIRST_PAGE, ListQuery } from './management-query';

const FIRST: ListQuery = { ...DEFAULT_FILTERS, page: FIRST_PAGE };
const categories = { categories: [category('1', 'Agua', 'agua'), category('2', 'Luz', 'luz')] };

describe('ManagementListStore', () => {
  let http: HttpTestingController;
  let store: ManagementListStore;

  beforeEach(() => {
    sessionStorage.clear();
    TestBed.configureTestingModule({
      providers: [provideHttpClient(withInterceptors([authInterceptor])), provideHttpClientTesting(), ManagementListStore],
    });
    http = TestBed.inject(HttpTestingController);
    store = TestBed.inject(ManagementListStore);
  });

  afterEach(() => http.verify());

  function ready(): Extract<ListState, { kind: 'ready' }> {
    const state = store.state();
    if (state.kind !== 'ready') {
      throw new Error(`Expected ready, got ${state.kind}`);
    }
    return state;
  }

  /** Answers the catalog and returns the pending list requests. */
  function answerCatalog(): void {
    replyData(expectOperation(http, 'ManagementCategories'), categories);
  }

  function nextList(): TestRequest {
    return expectOperation(http, 'AdminComplaints');
  }

  function noList(): void {
    expect(pending(http, 'AdminComplaints')).toHaveLength(0);
  }

  it('loads the catalog, then the first page with 20 items and the filters', () => {
    store.show({ ...FIRST, category: '1', status: 'NEW', visibility: 'hidden' });
    answerCatalog();
    const request = nextList();
    expect(variablesOf(request)).toEqual({ categoryId: '1', status: 'NEW', visibility: 'HIDDEN', first: 20 });
    replyData(request, listData([listNode('5')]));
    expect(ready().page.items.map((item) => item.id)).toEqual(['5']);
    expect(store.categories().map((entry) => entry.name)).toEqual(['Agua', 'Luz']);
  });

  it('does not fetch the catalog again for the next query', () => {
    store.show(FIRST);
    answerCatalog();
    replyData(nextList(), listData([listNode('5')]));
    store.show({ ...FIRST, status: 'RESOLVED' });
    expect(pending(http, 'ManagementCategories')).toHaveLength(0);
    replyData(nextList(), listData([]));
  });

  it('asks for the next page with first/after and the previous one with last/before', () => {
    store.show({ ...FIRST, page: { kind: 'after', cursor: 'c20' } });
    answerCatalog();
    const forward = nextList();
    expect(variablesOf(forward)).toMatchObject({ first: 20, after: 'c20' });
    replyData(forward, listData([listNode('6')]));

    store.show({ ...FIRST, page: { kind: 'before', cursor: 'c20' } });
    const backward = nextList();
    const variables = variablesOf(backward);
    expect(variables).toMatchObject({ last: 20, before: 'c20' });
    expect(variables['first']).toBeUndefined();
    replyData(backward, listData([listNode('5')]));
  });

  it('does not request again for the query already shown or loading', () => {
    store.show(FIRST);
    answerCatalog();
    store.show({ ...FIRST });
    const only = pending(http, 'AdminComplaints');
    expect(only).toHaveLength(1);
    const [request] = only;
    if (request === undefined) {
      throw new Error('No list request');
    }
    replyData(request, listData([listNode('5')]));
    store.show({ ...FIRST });
    noList();
  });

  it('ignores a late answer for an older filter', () => {
    store.show(FIRST);
    answerCatalog();
    const older = nextList();
    store.show({ ...FIRST, status: 'RESOLVED' });
    const newer = nextList();
    replyData(newer, listData([listNode('9', { status: 'RESOLVED' })]));
    // The first request was cancelled; a response for it can no longer be delivered.
    expect(older.cancelled).toBe(true);
    expect(ready().page.items.map((item) => item.id)).toEqual(['9']);
  });

  it('refresh reads the current page again and keeps the list until the answer arrives', () => {
    store.show(FIRST);
    answerCatalog();
    replyData(nextList(), listData([listNode('5'), listNode('6')]));
    store.refresh();
    expect(ready().page.items).toHaveLength(2);
    replyData(nextList(), listData([listNode('6')]));
    expect(ready().page.items.map((item) => item.id)).toEqual(['6']);
  });

  describe('empty pages with positional cursors', () => {
    it('plans at most three requests and always ends on the first page', () => {
      const after = planRecovery({ ...FIRST, page: { kind: 'after', cursor: 'c40' } });
      expect(after.map((query) => query.page.kind)).toEqual(['after', 'before', 'first']);
      expect(planRecovery({ ...FIRST, page: { kind: 'before', cursor: 'c40' } }).map((query) => query.page.kind)).toEqual([
        'before',
        'first',
      ]);
      expect(planRecovery(FIRST)).toHaveLength(1);
    });

    it('recovers an empty `after` page with `before` the same position', () => {
      store.show({ ...FIRST, status: 'NEW', page: { kind: 'after', cursor: 'c40' } });
      answerCatalog();
      replyData(nextList(), listData([]));
      const fallback = nextList();
      expect(variablesOf(fallback)).toMatchObject({ last: 20, before: 'c40', status: 'NEW' });
      replyData(fallback, listData([listNode('7')]));
      const state = ready();
      expect(state.effective.page).toEqual({ kind: 'before', cursor: 'c40' });
      expect(state.effective.status).toBe('NEW');
      expect(state.notice).toBe('page-moved');
      noList();
    });

    it('falls back to the first page when `before` is empty too, keeping the filters', () => {
      store.show({ ...FIRST, visibility: 'hidden', page: { kind: 'after', cursor: 'c400' } });
      answerCatalog();
      replyData(nextList(), listData([]));
      replyData(nextList(), listData([]));
      const last = nextList();
      expect(variablesOf(last)).toMatchObject({ first: 20, visibility: 'HIDDEN' });
      expect(variablesOf(last)['after']).toBeUndefined();
      replyData(last, listData([listNode('1')]));
      expect(ready().effective).toEqual({ ...FIRST, visibility: 'hidden' });
      expect(ready().notice).toBe('page-moved');
    });

    it('ends in the empty state without looping when even the first page is empty', () => {
      store.show({ ...FIRST, page: { kind: 'after', cursor: 'c40' } });
      answerCatalog();
      replyData(nextList(), listData([]));
      replyData(nextList(), listData([]));
      replyData(nextList(), listData([]));
      expect(ready().page.items).toEqual([]);
      expect(ready().effective.page).toEqual(FIRST_PAGE);
      noList();
    });

    it('recovers an empty `before` page through the first page', () => {
      store.show({ ...FIRST, page: { kind: 'before', cursor: 'c2' } });
      answerCatalog();
      replyData(nextList(), listData([]));
      replyData(nextList(), listData([listNode('1')]));
      expect(ready().effective.page).toEqual(FIRST_PAGE);
    });

    it('does not request again when the URL is corrected to the page that was loaded', () => {
      store.show({ ...FIRST, page: { kind: 'after', cursor: 'c40' } });
      answerCatalog();
      replyData(nextList(), listData([]));
      replyData(nextList(), listData([listNode('7')]));
      store.show(ready().effective);
      noList();
    });
  });

  it('drops an unknown category explicitly and shows the first page without it', () => {
    store.show({ ...FIRST, category: '99', status: 'NEW', page: { kind: 'after', cursor: 'c20' } });
    answerCatalog();
    const request = nextList();
    const variables = variablesOf(request);
    expect(variables['categoryId']).toBeUndefined();
    expect(variables['after']).toBeUndefined();
    expect(variables['status']).toBe('NEW');
    replyData(request, listData([listNode('3')]));
    expect(ready().notice).toBe('category-unknown');
    expect(ready().effective.category).toBeNull();
  });

  describe('failures', () => {
    it('reports a connection problem and can retry', () => {
      store.show(FIRST);
      replyNetworkFailure(expectOperation(http, 'ManagementCategories'));
      expect(store.state()).toEqual({ kind: 'error', failure: 'connection' });
      store.retry();
      expect(store.state().kind).toBe('loading');
      answerCatalog();
      replyData(nextList(), listData([]));
      expect(ready().page.items).toEqual([]);
    });

    it('reports an invalid pagination cursor', () => {
      store.show({ ...FIRST, page: { kind: 'after', cursor: 'zz' } });
      answerCatalog();
      replyError(nextList(), 'INVALID_PAGINATION');
      expect(store.state()).toEqual({ kind: 'error', failure: 'invalid-pagination' });
    });

    it('reports a forbidden role', () => {
      store.show(FIRST);
      answerCatalog();
      replyError(nextList(), 'FORBIDDEN');
      expect(store.state()).toEqual({ kind: 'error', failure: 'forbidden' });
    });

    it('rejects an answer that does not match the contract', () => {
      store.show(FIRST);
      answerCatalog();
      replyData(nextList(), { adminComplaints: { nodes: [{ id: 5 }], pageInfo: {} } });
      expect(store.state()).toEqual({ kind: 'error', failure: 'unexpected' });
    });
  });
});
