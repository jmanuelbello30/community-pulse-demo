import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { signal } from '@angular/core';
import { TestBed } from '@angular/core/testing';
import { Router, provideRouter } from '@angular/router';
import { RouterTestingHarness } from '@angular/router/testing';
import {
  expectOperation,
  replyData,
  replyError,
  replyNetworkFailure,
  variablesOf,
} from '../../../testing/graphql-testing';
import { SessionService } from '../../core/auth/session.service';
import { isObject } from '../../core/graphql/decode';
import { ResidentListConnection } from './resident-api';
import { ResidentDetailPage } from './resident-detail';
import { ResidentListPage } from './resident-list';
import { ResidentSanction } from './resident-sanction';

const LIST = '/residente/reclamos';
const category = { id: '2', name: 'Agua', slug: 'agua' };
const card = {
  id: '11',
  title: 'Filtración',
  description: 'Cae agua.',
  status: 'NEW',
  createdAt: '2026-11-10T12:00:00-03:00',
  category,
  supportsCount: 8,
  viewerHasSupported: true,
  viewerIsAuthor: false,
  hasPendingReports: false,
  viewerHasReported: false,
  anonymous: true,
  author: { name: 'Private author', unit: '42' },
};
const pageInfo = { hasNextPage: true, hasPreviousPage: true, startCursor: 'c7', endCursor: 'c12' };

describe('resident complaint list', () => {
  let harness: RouterTestingHarness;
  let http: HttpTestingController;
  let router: Router;
  const blocked = signal(false);

  beforeEach(async () => {
    blocked.set(false);
    TestBed.configureTestingModule({
      providers: [
        provideRouter([
          { path: 'residente/reclamos', component: ResidentListPage },
          { path: 'residente/reclamos/:id', component: ResidentDetailPage },
        ]),
        provideHttpClient(),
        provideHttpClientTesting(),
        { provide: SessionService, useValue: { user: signal({ role: 'resident' }) } },
        { provide: ResidentSanction, useValue: { blocked, observeError: vi.fn() } },
      ],
    });
    http = TestBed.inject(HttpTestingController);
    router = TestBed.inject(Router);
    harness = await RouterTestingHarness.create();
  });

  afterEach(() => http.verify());

  const root = (): HTMLElement => harness.fixture.nativeElement;
  async function open(path = LIST): Promise<void> {
    await harness.navigateByUrl(path, ResidentListPage);
  }

  function catalog(): void {
    replyData(expectOperation(http, 'ResidentCategories'), { categories: [category] });
    harness.detectChanges();
  }

  function list(
    nodes = [card],
    metadata: Omit<ResidentListConnection, 'nodes'> = {
      totalCount: nodes.length,
      rangeStart: nodes.length ? 1 : null,
      rangeEnd: nodes.length || null,
      pageInfo: { hasNextPage: false, hasPreviousPage: false, startCursor: null, endCursor: null },
    },
  ) {
    const request = expectOperation(http, 'ResidentComplaints');
    replyData(request, { complaints: { nodes, ...metadata } });
    harness.detectChanges();
    return variablesOf(request);
  }

  function href(selector: string): string {
    const value = root().querySelector(selector)?.getAttribute('href');
    if (!value) throw new Error(`Missing link ${selector}`);
    return value;
  }

  it('renders the server range and keeps the search, filters and cursor through detail and back', async () => {
    const url = `${LIST}?category=2&status=new&q=agua&after=c6`;
    await open(url);
    catalog();
    const otherCards = Array.from({ length: 4 }, (_, index) => ({
      ...card, id: `2${index}`, viewerHasSupported: false,
    }));
    const secondPage = { totalCount: 21, rangeStart: 7, rangeEnd: 12, pageInfo };
    const variables = { categoryId: '2', status: 'NEW', search: 'agua', first: 6, after: 'c6' };
    expect(list([card, card, ...otherCards], secondPage)).toEqual(variables);
    expect(root().querySelectorAll('.card')).toHaveLength(5);
    expect(root().querySelectorAll('.card .supported')).toHaveLength(1);
    expect(root().querySelector('.supported')?.textContent?.trim()).toBe('Ya apoyaste');
    expect(root().querySelector('.support-status:not(.supported)')?.textContent?.trim()).toBe('Sin apoyar');
    expect(root().textContent).toContain('8 apoyos');
    expect(root().textContent).toContain('Página 2 de 4');
    expect(root().textContent).toContain('7–12 de 21 reclamos');
    expect(root().textContent).toContain('Publicación anónima');
    expect(root().textContent).not.toContain('Private author');
    expect(href('.previous')).toBe(`${LIST}?category=2&status=new&q=agua&page=1`);
    expect(href('.next')).toBe(`${LIST}?category=2&status=new&q=agua&page=3`);
    const detail = href('.detail-link');
    expect(detail).toBe(`${LIST}/11?category=2&status=new&q=agua&after=c6`);
    await harness.navigateByUrl(detail, ResidentDetailPage);
    replyData(expectOperation(http, 'ResidentComplaintDetail'), {
      complaint: { ...card, viewerHasSupported: false, viewerHasPendingReport: false, resolution: null },
    });
    expect(href('nav a')).toBe(url);
    await open(href('nav a'));
    catalog();
    expect(list([{ ...card, hasPendingReports: true }, ...otherCards,
      { ...card, id: '24', viewerHasReported: true }], secondPage)).toEqual(variables);
    expect(Array.from(root().querySelectorAll('.card .report-badge'), (badge) => badge.textContent?.trim()))
      .toEqual(['Reclamo denunciado']);
    expect(root().querySelector<HTMLInputElement>('input[type="search"]')?.value).toBe('agua');
  });

  it('loads a numbered URL with only first and page and matches the equivalent cursor summary', async () => {
    const filters = `${LIST}?category=2&status=new&q=agua`;
    const metadata = { totalCount: 21, rangeStart: 7, rangeEnd: 12, pageInfo };
    await open(`${filters}&before=c13`);
    catalog();
    expect(list([card], metadata)).toEqual({
      categoryId: '2', status: 'NEW', search: 'agua', last: 6, before: 'c13',
    });
    const legacySummary = root().querySelector('.page-summary')?.textContent;

    await open(`${filters}&page=2&after=old&before=older`);
    const request = expectOperation(http, 'ResidentComplaints');
    expect(variablesOf(request)).toEqual({ categoryId: '2', status: 'NEW', search: 'agua', first: 6, page: 2 });
    const body: unknown = request.request.body;
    expect(isObject(body) ? body['query'] : undefined).toMatch(/\$page: Int\b.*page: \$page/s);
    replyData(request, { complaints: { nodes: [card], ...metadata } });
    harness.detectChanges();
    expect(root().querySelector('.page-summary')?.textContent).toBe(legacySummary);
    expect(root().querySelector('[aria-current="page"]')?.textContent?.trim()).toBe('Página 2');

    const input = root().querySelector<HTMLInputElement>('input[type="search"]');
    const last = root().querySelector<HTMLAnchorElement>('a[aria-label="Página 4"]');
    if (!input || !last) throw new Error('Missing search field or last page link');
    expect(last.getAttribute('href')).toBe(`${filters}&page=4`);
    input.value = 'Unsubmitted text';
    input.dispatchEvent(new Event('input'));
    last.click();
    await harness.fixture.whenStable();
    harness.detectChanges();
    expect(document.activeElement).toBe(root().querySelector('.results'));
    expect(router.url).toBe(`${filters}&page=4`);
    expect(input.value).toBe('Unsubmitted text');
    expect(list([card], { ...metadata, rangeStart: 19, rangeEnd: 21 })).toEqual({
      categoryId: '2', status: 'NEW', search: 'agua', first: 6, page: 4,
    });
    expect(href('.detail-link')).toBe(`${LIST}/11?category=2&status=new&q=agua&page=4`);
    expect(href('.previous')).toBe(`${filters}&page=3`);
    expect(root().querySelector<HTMLButtonElement>('button.next')?.disabled).toBe(true);
  });

  it('keeps the first and last page links and elides long page lists', async () => {
    await open(`${LIST}?page=1`);
    catalog();
    const metadata = { totalCount: 60, rangeStart: 1, rangeEnd: 6, pageInfo };
    expect(list([card], metadata)).toEqual({ first: 6, page: 1 });
    expect(root().querySelector<HTMLButtonElement>('button.previous')?.disabled).toBe(true);
    expect(href('.next')).toBe(`${LIST}?page=2`);

    await open(`${LIST}?page=5`);
    list([card], { ...metadata, rangeStart: 25, rangeEnd: 30 });
    expect(href('a[aria-label="Página 1"]')).toBe(`${LIST}?page=1`);
    expect(href('a[aria-label="Página 10"]')).toBe(`${LIST}?page=10`);
    expect(root().querySelectorAll('.page-gap[aria-hidden="true"]')).toHaveLength(2);
    expect(root().querySelectorAll('.page-number')).toHaveLength(3);
  });

  it('queries backwards, cancels an obsolete request, and clears the cursor when a filter changes', async () => {
    await open(`${LIST}?category=2&q=agua&before=c7`);
    catalog();
    const stale = expectOperation(http, 'ResidentComplaints');
    expect(variablesOf(stale)).toEqual({ categoryId: '2', search: 'agua', last: 6, before: 'c7' });
    const select = root().querySelectorAll('select')[1];
    if (!select) throw new Error('Missing status filter');
    select.value = 'resolved';
    select.dispatchEvent(new Event('change'));
    await harness.fixture.whenStable();
    harness.detectChanges();
    expect(stale.cancelled).toBe(true);
    expect(router.url).toBe(`${LIST}?category=2&status=resolved&q=agua`);
    expect(list([])).toEqual({ categoryId: '2', status: 'RESOLVED', search: 'agua', first: 6 });
    expect(root().textContent).toContain('No encontramos reclamos con estos filtros');
  });

  it('clears applied filters and pagination from the toolbar and cancels the filtered request', async () => {
    await open(`${LIST}?q=agua&category=2&status=new&page=2&before=old&after=older&other=keep`);
    catalog();
    const stale = expectOperation(http, 'ResidentComplaints');
    const input = root().querySelector<HTMLInputElement>('input[type="search"]');
    const clear = root().querySelector<HTMLButtonElement>('.filters button[type="button"]');
    if (!clear || !input) throw new Error('Missing clear button or search field');
    expect(clear.textContent?.trim()).toBe('Limpiar filtros');
    expect(input.value).toBe('agua');
    expect(Array.from(root().querySelectorAll('select'), (select) => select.value)).toEqual(['2', 'new']);
    input.value = 'Unsubmitted text';
    input.dispatchEvent(new Event('input'));
    clear.click();
    await harness.fixture.whenStable();
    harness.detectChanges();

    expect(stale.cancelled).toBe(true);
    expect(router.url).toBe(`${LIST}?other=keep`);
    expect(input.value).toBe('');
    expect(Array.from(root().querySelectorAll('select'), (select) => select.value)).toEqual(['', '']);
    expect(document.activeElement).toBe(input);
    expect(list([])).toEqual({ first: 6 });
    expect(root().textContent).toContain('Todavía no hay reclamos en tu comunidad');
    expect(root().textContent).not.toContain('Limpiar filtros');
  });

  it('offers clearing from filtered empty results but not for a cursor alone', async () => {
    await open(`${LIST}?after=next`);
    catalog();
    expect(list([])).toEqual({ first: 6, after: 'next' });
    expect(root().textContent).not.toContain('Limpiar filtros');
    await open(`${LIST}?q=agua`);
    list([]);
    const clear = root().querySelector<HTMLButtonElement>('cp-state-message button');
    expect(clear?.textContent?.trim()).toBe('Limpiar filtros');
    clear?.click();
    await harness.fixture.whenStable();
    harness.detectChanges();
    expect(router.url).toBe(LIST);
    expect(list()).toEqual({ first: 6 });
  });

  it('labels an anonymous own card from the server flag, not its support state', async () => {
    await open();
    catalog();
    list([{ ...card, viewerIsAuthor: true, viewerHasSupported: false }, { ...card, id: '12' }]);
    expect(Array.from(root().querySelectorAll('.support-status'), (status) => status.textContent?.trim()))
      .toEqual(['Tu reclamo', 'Ya apoyaste']);
    expect(root().textContent).not.toContain('Private author');
  });

  it('submits trimmed search with the existing filters and removes q when cleared', async () => {
    await open(`${LIST}?category=2&status=new&page=2`);
    catalog();
    const oldPage = expectOperation(http, 'ResidentComplaints');
    const input = root().querySelector<HTMLInputElement>('input[type="search"]');
    const form = input?.form;
    if (!input || !form) throw new Error('Missing search form');

    input.value = '  cañería rota  ';
    input.dispatchEvent(new Event('input'));
    form.dispatchEvent(new Event('submit', { cancelable: true }));
    await harness.fixture.whenStable();
    harness.detectChanges();
    expect(oldPage.cancelled).toBe(true);
    expect(router.url).toBe(`${LIST}?category=2&status=new&q=ca%C3%B1er%C3%ADa%20rota`);
    expect(list([])).toEqual({ categoryId: '2', status: 'NEW', search: 'cañería rota', first: 6 });
    expect(root().textContent).toContain('No encontramos reclamos con estos filtros');
    expect(root().querySelector('.page-summary')).toBeNull();

    input.value = '   ';
    input.dispatchEvent(new Event('input'));
    form.dispatchEvent(new Event('submit', { cancelable: true }));
    await harness.fixture.whenStable();
    harness.detectChanges();
    expect(router.url).toBe(`${LIST}?category=2&status=new`);
    expect(list()).toEqual({ categoryId: '2', status: 'NEW', first: 6 });
    expect(root().textContent).toContain('Página 1 de 1');
    expect(root().textContent).toContain('1–1 de 1 reclamo');
  });

  it('recovers an out-of-range numbered page and then shows the filtered empty state', async () => {
    await open(`${LIST}?category=2&q=agua&page=99`);
    catalog();
    expect(list([])).toEqual({ categoryId: '2', search: 'agua', first: 6, page: 99 });
    expect(root().textContent).toContain('No hay reclamos en esta página');
    expect(root().querySelector('.page-summary')).toBeNull();
    root().querySelector<HTMLButtonElement>('cp-state-message button')?.click();
    await harness.fixture.whenStable();
    harness.detectChanges();
    expect(router.url).toBe(`${LIST}?category=2&q=agua`);
    expect(list([])).toEqual({ categoryId: '2', search: 'agua', first: 6 });
    expect(root().textContent).toContain('No encontramos reclamos con estos filtros');
    expect(root().querySelector('.pagination')).toBeNull();
  });

  it.each(['0', '-1', '1.5', '2147483648', '2&page=3'])('rejects invalid numbered URL %s before querying', async (page) => {
    await open(`${LIST}?q=agua&page=${page}`);
    catalog();
    http.expectNone((request) => request.url === '/graphql');
    expect(root().textContent).toContain('Página no disponible');
    root().querySelector<HTMLButtonElement>('cp-state-message button')?.click();
    await harness.fixture.whenStable();
    harness.detectChanges();
    expect(router.url).toBe(`${LIST}?q=agua`);
    expect(list()).toEqual({ search: 'agua', first: 6 });
  });

  it('recovers an empty stale page without clearing the search or showing a page count for zero results', async () => {
    await open(`${LIST}?q=agua&after=stale`);
    catalog();
    expect(list([], {
      totalCount: 1, rangeStart: null, rangeEnd: null,
      pageInfo: { ...pageInfo, startCursor: null, endCursor: null, hasNextPage: false },
    })).toEqual({ search: 'agua', first: 6, after: 'stale' });
    expect(root().textContent).toContain('No hay reclamos en esta página');
    expect(root().querySelector('.page-summary')).toBeNull();
    root().querySelector<HTMLButtonElement>('cp-state-message button')?.click();
    await harness.fixture.whenStable();
    harness.detectChanges();
    expect(router.url).toBe(`${LIST}?q=agua`);
    expect(list([])).toEqual({ search: 'agua', first: 6 });
    expect(root().textContent).toContain('No encontramos reclamos con estos filtros');
    expect(root().querySelector('.page-summary')).toBeNull();
  });

  it('recovers an invalid cursor on demand and retries temporary failures without losing filters', async () => {
    await open(`${LIST}?status=new&q=agua&after=bad`);
    catalog();
    replyError(expectOperation(http, 'ResidentComplaints'), 'INVALID_PAGINATION');
    harness.detectChanges();
    expect(root().textContent).toContain('Página no disponible');
    root().querySelector<HTMLButtonElement>('cp-state-message button')?.click();
    await harness.fixture.whenStable();
    harness.detectChanges();
    const request = expectOperation(http, 'ResidentComplaints');
    expect(variablesOf(request)).toEqual({ status: 'NEW', search: 'agua', first: 6 });
    replyNetworkFailure(request);
    harness.detectChanges();
    expect(root().textContent).toContain('No pudimos cargar los reclamos');
    root().querySelector<HTMLButtonElement>('cp-state-message button')?.click();
    harness.detectChanges();
    expect(list()).toEqual({ status: 'NEW', search: 'agua', first: 6 });
  });

  it('keeps the list and detail available during a restriction but removes the publish link', async () => {
    blocked.set(true);
    await open();
    catalog();
    list();
    expect(root().querySelector('a.publish')).toBeNull();
    expect(root().querySelector<HTMLButtonElement>('button.publish')?.disabled).toBe(true);
    expect(root().textContent).toContain('restricción temporal');
    expect(href('.detail-link')).toBe(`${LIST}/11`);
  });
});
