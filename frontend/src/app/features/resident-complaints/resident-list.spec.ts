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

  function list(nodes = [card], info = pageInfo) {
    const request = expectOperation(http, 'ResidentComplaints');
    replyData(request, { complaints: { nodes, pageInfo: info } });
    harness.detectChanges();
    return variablesOf(request);
  }

  function href(selector: string): string {
    const value = root().querySelector(selector)?.getAttribute('href');
    if (!value) throw new Error(`Missing link ${selector}`);
    return value;
  }

  it('renders unique anonymous cards without inline support and keeps the filtered cursor through detail and back', async () => {
    const url = `${LIST}?category=2&status=new&after=c6`;
    await open(url);
    catalog();
    expect(list([card, card])).toEqual({ categoryId: '2', status: 'NEW', first: 6, after: 'c6' });
    expect(root().querySelectorAll('.card')).toHaveLength(1);
    expect(root().textContent).toContain('8 apoyos');
    expect(root().textContent).toContain('Publicación anónima');
    expect(root().textContent).not.toContain('Private author');
    expect(href('.previous')).toBe(`${LIST}?category=2&status=new&before=c7`);
    expect(href('.next')).toBe(`${LIST}?category=2&status=new&after=c12`);
    const detail = href('.detail-link');
    expect(detail).toBe(`${LIST}/11?category=2&status=new&after=c6`);
    await harness.navigateByUrl(detail, ResidentDetailPage);
    replyData(expectOperation(http, 'ResidentComplaintDetail'), {
      complaint: { ...card, viewerHasSupported: false },
    });
    expect(href('nav a')).toBe(url);
    await open(href('nav a'));
    catalog();
    expect(list()).toEqual({ categoryId: '2', status: 'NEW', first: 6, after: 'c6' });
  });

  it('queries backwards, cancels an obsolete request, and clears the cursor when a filter changes', async () => {
    await open(`${LIST}?category=2&before=c7`);
    catalog();
    const stale = expectOperation(http, 'ResidentComplaints');
    expect(variablesOf(stale)).toEqual({ categoryId: '2', last: 6, before: 'c7' });
    const select = root().querySelectorAll('select')[1];
    if (!select) throw new Error('Missing status filter');
    select.value = 'resolved';
    select.dispatchEvent(new Event('change'));
    await harness.fixture.whenStable();
    harness.detectChanges();
    expect(stale.cancelled).toBe(true);
    expect(router.url).toBe(`${LIST}?category=2&status=resolved`);
    expect(list([])).toEqual({ categoryId: '2', status: 'RESOLVED', first: 6 });
    expect(root().textContent).toContain('No encontramos reclamos con estos filtros');
  });

  it('recovers an invalid cursor on demand and retries temporary failures without losing filters', async () => {
    await open(`${LIST}?status=new&after=bad`);
    catalog();
    replyError(expectOperation(http, 'ResidentComplaints'), 'INVALID_PAGINATION');
    harness.detectChanges();
    expect(root().textContent).toContain('Página no disponible');
    root().querySelector<HTMLButtonElement>('cp-state-message button')?.click();
    await harness.fixture.whenStable();
    harness.detectChanges();
    const request = expectOperation(http, 'ResidentComplaints');
    expect(variablesOf(request)).toEqual({ status: 'NEW', first: 6 });
    replyNetworkFailure(request);
    harness.detectChanges();
    expect(root().textContent).toContain('No pudimos cargar los reclamos');
    root().querySelector<HTMLButtonElement>('cp-state-message button')?.click();
    harness.detectChanges();
    expect(list()).toEqual({ status: 'NEW', first: 6 });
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
