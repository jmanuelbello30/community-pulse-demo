import { provideHttpClient, withInterceptors } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { TestBed } from '@angular/core/testing';
import { provideRouter } from '@angular/router';
import { RouterTestingHarness } from '@angular/router/testing';
import { rankedNode } from '../../../testing/assembly-fixtures';
import { expectOperation, replyData, userData, variablesOf } from '../../../testing/graphql-testing';
import { routes } from '../../app.routes';
import { authInterceptor } from '../../core/graphql/auth.interceptor';

describe('summary ranking', () => {
  it('labels only complaints with pending reports and keeps counts and ranking order', async () => {
    sessionStorage.setItem('community-pulse.session-token', 'stored');
    TestBed.configureTestingModule({
      providers: [provideRouter(routes), provideHttpClient(withInterceptors([authInterceptor])), provideHttpClientTesting()],
    });
    const http = TestBed.inject(HttpTestingController);
    const harness = await RouterTestingHarness.create();
    const navigation = harness.navigateByUrl('/resumen?from=2026-11-01&to=2026-11-18');
    replyData(await vi.waitFor(() => expectOperation(http, 'Me')), { me: userData() });
    await navigation;

    const request = await vi.waitFor(() => expectOperation(http, 'ComplaintStats'));
    expect(variablesOf(request)).toEqual({ from: '2026-11-01', to: '2026-11-18', topLimit: 5 });
    expect(request.request.body).toMatchObject({ query: expect.stringMatching(/\bhasPendingReports\b/) });
    replyData(request, {
      complaintStats: {
        period: { from: '2026-11-01', to: '2026-11-18', timeZone: 'America/Santiago', days: 18 },
        totalComplaints: 40,
        supportsSum: 321,
        byStatus: [
          { status: 'NEW', count: 8 },
          { status: 'IN_REVIEW', count: 10 },
          { status: 'IN_PROGRESS', count: 12 },
          { status: 'RESOLVED', count: 10 },
        ],
        byCategory: [],
        weekly: [],
        topComplaints: [
          rankedNode('9', { affectedCount: 34 }),
          rankedNode('2', { affectedCount: 28, hasPendingReports: true, anonymous: true }),
        ],
      },
    });
    await harness.fixture.whenStable();
    harness.detectChanges();

    const root: HTMLElement = harness.fixture.nativeElement;
    const rows = Array.from(root.querySelectorAll('cp-top-complaints ol li'), (row) => [
      row.querySelector('h3')?.textContent?.trim(),
      row.querySelector('cp-supports-chip')?.textContent?.trim(),
      row.querySelector('cp-status-chip')?.textContent?.trim(),
      row.querySelector('.pending-report')?.textContent?.trim() ?? null,
      row.querySelector('.anon')?.textContent?.trim() ?? null,
    ]);
    expect(rows).toEqual([
      ['Reclamo 9', '34 apoyos', 'Nuevo', null, null],
      ['Reclamo 2', '28 apoyos', 'Nuevo', 'Denuncia pendiente', 'Publicación anónima'],
    ]);
    expect(Array.from(root.querySelectorAll('cp-kpi-cards .value'), (entry) => entry.textContent?.trim())).toEqual([
      '40', '8', '22', '10',
    ]);
    expect(root.querySelector('cp-top-complaints .foot')?.textContent).toContain('321 apoyos');
    http.verify();
  });

  afterEach(() => sessionStorage.clear());
});
