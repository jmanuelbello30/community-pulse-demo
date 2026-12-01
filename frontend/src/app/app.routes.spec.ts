import { provideHttpClient, withInterceptors } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { TestBed } from '@angular/core/testing';
import { provideRouter, Router } from '@angular/router';
import { RouterTestingHarness } from '@angular/router/testing';
import { expectOperation, pending, replyData, userData } from '../testing/graphql-testing';
import { routes } from './app.routes';
import { authInterceptor } from './core/graphql/auth.interceptor';

describe('resident routing', () => {
  let http: HttpTestingController;
  let harness: RouterTestingHarness;

  beforeEach(async () => {
    sessionStorage.setItem('community-pulse.session-token', 'stored-session');
    TestBed.configureTestingModule({
      providers: [provideRouter(routes), provideHttpClient(withInterceptors([authInterceptor])), provideHttpClientTesting()],
    });
    http = TestBed.inject(HttpTestingController);
    harness = await RouterTestingHarness.create();
  });

  afterEach(() => {
    http.verify();
    sessionStorage.removeItem('community-pulse.session-token');
  });

  async function restore(url: string, user: Record<string, unknown>): Promise<void> {
    const navigation = harness.navigateByUrl(url);
    let requested = pending(http, 'Me');
    await vi.waitFor(() => {
      if (requested.length === 0) requested = pending(http, 'Me');
      expect(requested).toHaveLength(1);
    });
    for (const request of requested) {
      expect(request.request.headers.get('Authorization')).toBe('Bearer stored-session');
      http.expectNone('/graphql');
      replyData(request, { me: user });
    }
    await navigation;
    harness.detectChanges();
  }

  it('redirects the restored resident home to the community list', async () => {
    await restore('/', userData('resident'));
    expect(TestBed.inject(Router).url).toBe('/residente/reclamos');
    replyData(expectOperation(http, 'ResidentCategories'), { categories: [] });
    replyData(expectOperation(http, 'ResidentComplaints'), {
      complaints: {
        nodes: [], totalCount: 0, rangeStart: null, rangeEnd: null,
        pageInfo: { hasNextPage: false, hasPreviousPage: false, startCursor: null, endCursor: null },
      },
    });
  });

  it('rejects a direct resident URL when the stored session is administrative', async () => {
    await restore('/residente/reclamos/nuevo', userData('admin'));
    expect(TestBed.inject(Router).url).toBe('/sin-acceso');
    http.expectNone('/graphql');
  });

  it('loads a direct detail during a sanction but disables writes', async () => {
    const activeSanction = { startsAt: '2026-11-25T10:00:00-03:00', endsAt: new Date(Date.now() + 60_000).toISOString() };
    await restore('/residente/reclamos/11', { ...userData('resident'), activeSanction });
    expect(TestBed.inject(Router).url).toBe('/residente/reclamos/11');
    replyData(expectOperation(http, 'ResidentComplaintDetail'), {
      complaint: {
        id: '11', title: 'Fuga de agua', description: 'Descripción del reclamo.', status: 'NEW',
        anonymous: true, supportsCount: 28, viewerHasSupported: false, viewerIsAuthor: false, author: null,
        hasPendingReports: false, viewerHasReported: false, viewerHasPendingReport: false,
        category: { id: '1', name: 'Agua', slug: 'agua' }, createdAt: '2026-11-25T10:00:00-03:00', resolution: null,
      },
    });
    harness.detectChanges();
    const detail = harness.routeNativeElement;
    expect(detail?.textContent).toContain('Descripción del reclamo.');
    expect(detail?.textContent).toContain('Sanción temporal.');
    expect(detail?.querySelector<HTMLButtonElement>('button.primary')?.disabled).toBe(true);

    await harness.navigateByUrl('/residente/reclamos/nuevo');
    replyData(expectOperation(http, 'ResidentCategories'), { categories: [] });
    harness.detectChanges();
    expect(harness.routeNativeElement?.querySelector<HTMLButtonElement>('button[type="submit"]')?.disabled).toBe(true);
    http.expectNone('/graphql');
  });
});
