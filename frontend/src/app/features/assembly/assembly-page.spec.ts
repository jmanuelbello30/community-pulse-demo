import { provideHttpClient, withInterceptors } from '@angular/common/http';
import { HttpTestingController, TestRequest, provideHttpClientTesting } from '@angular/common/http/testing';
import { TestBed } from '@angular/core/testing';
import { Router, provideRouter } from '@angular/router';
import { RouterTestingHarness } from '@angular/router/testing';
import { routes } from '../../app.routes';
import { authInterceptor } from '../../core/graphql/auth.interceptor';
import { assemblyData, emptyAssemblyData, rankedNode } from '../../../testing/assembly-fixtures';
import {
  expectOperation,
  pending,
  replyData,
  replyNetworkFailure,
  userData,
  variablesOf,
} from '../../../testing/graphql-testing';

const TOKEN_KEY = 'community-pulse.session-token';
const URL = '/asamblea?from=2026-11-01&to=2026-11-18';

describe('assembly report screen', () => {
  let http: HttpTestingController;
  let harness: RouterTestingHarness;
  let router: Router;
  let print: ReturnType<typeof vi.spyOn>;

  beforeEach(async () => {
    sessionStorage.clear();
    sessionStorage.setItem(TOKEN_KEY, 'stored');
    print = vi.spyOn(window, 'print').mockImplementation(() => undefined);
    TestBed.configureTestingModule({
      providers: [provideRouter(routes), provideHttpClient(withInterceptors([authInterceptor])), provideHttpClientTesting()],
    });
    http = TestBed.inject(HttpTestingController);
    router = TestBed.inject(Router);
    harness = await RouterTestingHarness.create();
  });

  afterEach(() => {
    http.verify();
    print.mockRestore();
  });

  const op = (name: string): Promise<TestRequest> => vi.waitFor(() => expectOperation(http, name));
  const root = (): HTMLElement => harness.fixture.nativeElement;
  /** Text of the page; non-breaking spaces (Intl percent format) become plain spaces. */
const text = (): string => (root().textContent ?? '').replace(/ /g, ' ');

  async function settle(): Promise<void> {
    await new Promise<void>((resolve) => setTimeout(resolve));
    harness.detectChanges();
    await harness.fixture.whenStable();
  }

  function element(selector: string): HTMLElement {
    const found = root().querySelector<HTMLElement>(selector);
    if (found === null) {
      throw new Error(`Missing ${selector}`);
    }
    return found;
  }

  async function open(url: string, role: 'admin' | 'resident' = 'admin'): Promise<void> {
    const navigation = harness.navigateByUrl(url);
    replyData(await op('Me'), { me: userData(role) });
    await navigation;
    await settle();
  }

  async function openReport(data: Record<string, unknown> = assemblyData(), url = URL): Promise<TestRequest> {
    await open(url);
    const request = await op('AssemblyReport');
    replyData(request, data);
    await settle();
    return request;
  }

  const printButton = (): HTMLButtonElement => {
    const button = element('button.print');
    if (!(button instanceof HTMLButtonElement)) {
      throw new Error('Not a button');
    }
    return button;
  };

  it('sends a resident to the screen without access', async () => {
    await open(URL, 'resident');
    expect(router.url).toBe('/sin-acceso');
    expect(pending(http, 'AssemblyReport')).toHaveLength(0);
  });

  it('requests the period of the URL and prints the real figures', async () => {
    const request = await openReport();
    expect(variablesOf(request)).toEqual({ from: '2026-11-01', to: '2026-11-18', topLimit: 10 });
    expect(text()).toContain('Reporte para la asamblea');
    expect(element('h1').textContent).toBe('Reporte para la asamblea');
    expect(text()).toContain('Torres del Sol');
    expect(text()).toContain('1 nov 2026 – 18 nov 2026');
    expect(text()).toContain('18 de noviembre de 2026, 18:45 h');
    expect(root().querySelectorAll('.kpi')).toHaveLength(5);
    expect(root().querySelectorAll('.cat')).toHaveLength(4);
    expect(root().querySelectorAll('tbody tr')).toHaveLength(2);
    expect(text()).toContain('Tasa de resolución: 25,0%');
  });

  it('names the session user as who generated it, once, and never claims a responsible administrator', async () => {
    await openReport();
    expect(text()).toContain('Generado por');
    expect(text()).toContain('Marcos Vidal');
    expect(text().match(/Generado el/g)).toHaveLength(1);
    expect(text().match(/Generado por/g)).toHaveLength(1);
    expect(text()).not.toContain('Administrador responsable');
  });

  it('does not show the demo label, the illustrative figure or the removed tags', async () => {
    await openReport();
    for (const forbidden of ['Datos de demostración', '55%', 'Catálogo consistente', 'Prioridad ciudadana', '()']) {
      expect(text()).not.toContain(forbidden);
    }
  });

  it('explains the state figures, the ranking order and that supports are not unique residents', async () => {
    await openReport();
    expect(text()).toContain('no resoluciones ocurridas dentro de él');
    expect(text()).toContain('primero el reclamo más reciente');
    expect(text()).toContain('Los apoyos no representan residentes únicos');
    expect(text()).toContain('Se muestran los 2 reclamos con más apoyos de 40 del período');
  });

  it('states what the document is and that it is not official', async () => {
    await openReport();
    const footer = element('.doc-foot').textContent ?? '';
    expect(footer).toContain('Reporte informativo para apoyar la toma de decisiones en la asamblea');
    expect(footer).toContain('reclamos visibles creados en el período seleccionado');
    expect(footer).toContain('estados y apoyos actualizados a la fecha de generación');
  });

  it('shows no personal data in the ranking table', async () => {
    await openReport();
    const table = element('table').textContent ?? '';
    expect(table).not.toContain('Ana Morales');
    expect(table).toContain('34');
  });

  it('shows "Sin datos" and zero counts, never 100 %, for a period without complaints', async () => {
    await openReport(emptyAssemblyData());
    expect(text()).toContain('Sin datos');
    expect(text()).not.toMatch(/100(,0)? ?%/);
    expect(text()).toContain('No hay reclamos creados en el período seleccionado');
    expect(text()).toContain('no hay categorías que mostrar');
    expect(printButton().disabled).toBe(false);
  });

  describe('printing', () => {
    it('prints the pending report label in the ranking without changing counts or order', async () => {
      const request = await openReport(assemblyData({
        prioritizedComplaints: [
          rankedNode('9', { affectedCount: 34 }),
          rankedNode('2', { affectedCount: 28, hasPendingReports: true }),
        ],
      }));
      expect(request.request.body).toMatchObject({ query: expect.stringMatching(/\bhasPendingReports\b/) });

      const rows = (): unknown[] => Array.from(element('.document').querySelectorAll('tbody tr'), (row) => {
        const label = row.querySelector('.pending-report');
        expect(label?.closest('.screen-only')).toBeFalsy();
        return [
          row.querySelector('.num')?.textContent?.trim(),
          row.querySelector('.title div')?.textContent?.trim(),
          row.querySelector('cp-supports-chip')?.textContent?.trim(),
          row.querySelector('cp-status-chip')?.textContent?.trim(),
          label?.textContent?.trim() ?? null,
        ];
      });
      const expected = [
        ['1', 'Reclamo 9', '34 apoyos', 'Nuevo', null],
        ['2', 'Reclamo 2', '28 apoyos', 'Nuevo', 'Denuncia pendiente'],
      ];
      const counts = (): (string | undefined)[] =>
        Array.from(element('.document').querySelectorAll('.kpi-value'), (entry) => entry.textContent?.trim());

      expect(rows()).toEqual(expected);
      expect(counts()).toEqual(['40', '8', '10', '12', '10']);
      print.mockImplementation(() => {
        expect(rows()).toEqual(expected);
        expect(counts()).toEqual(['40', '8', '10', '12', '10']);
      });
      printButton().click();
      expect(print).toHaveBeenCalledOnce();
      expect(pending(http, 'AssemblyReport')).toHaveLength(0);
    });

    it('is disabled while loading and while the report failed, and enabled with a report', async () => {
      await open(URL);
      expect(printButton().disabled).toBe(true);
      replyNetworkFailure(await op('AssemblyReport'));
      await settle();
      expect(printButton().disabled).toBe(true);
      expect(text()).toContain('No pudimos cargar el reporte');
      element('cp-state-message button').click();
      await settle();
      replyData(await op('AssemblyReport'), assemblyData());
      await settle();
      expect(printButton().disabled).toBe(false);
    });

    it('opens the browser print dialog once, without reloading or changing the generation time', async () => {
      await openReport();
      const before = element('.facts').textContent;
      printButton().click();
      await settle();
      expect(print).toHaveBeenCalledTimes(1);
      expect(element('.facts').textContent).toBe(before);
      expect(pending(http, 'AssemblyReport')).toHaveLength(0);
    });

    it('has a single print button', async () => {
      await openReport();
      expect(Array.from(root().querySelectorAll('button')).filter((b) => b.textContent?.includes('Imprimir'))).toHaveLength(1);
    });

    it('marks the controls as screen only and keeps the document printable', async () => {
      await openReport();
      expect(element('.actions').classList.contains('screen-only')).toBe(true);
      expect(element('.document').classList.contains('screen-only')).toBe(false);
    });
  });

  describe('period', () => {
    it('changing it loads the new period and never shows the old report under the new header', async () => {
      await openReport();
      const select = element('#period');
      if (!(select instanceof HTMLSelectElement)) {
        throw new Error('Not a select');
      }
      select.value = '2026-10';
      select.dispatchEvent(new Event('change'));
      await vi.waitFor(() => expect(router.url).toBe('/asamblea?from=2026-10-01&to=2026-10-31'));
      const request = await op('AssemblyReport');
      await settle();
      expect(variablesOf(request)).toMatchObject({ from: '2026-10-01', to: '2026-10-31' });
      expect(root().querySelector('.document')).toBeNull();
      expect(printButton().disabled).toBe(true);
      replyData(
        request,
        assemblyData({ period: { from: '2026-10-01', to: '2026-10-31', timeZone: 'America/Santiago', days: 31 } }),
      );
      await settle();
      expect(text()).toContain('1 oct 2026 – 31 oct 2026');
      expect(text()).not.toContain('1 nov 2026');
    });

    it('labels a valid range that is not a month as a custom period', async () => {
      await openReport(assemblyData(), '/asamblea?from=2026-09-01&to=2026-11-18');
      expect(text()).toContain('Período personalizado: 1 sep 2026 – 18 nov 2026');
    });

    it('warns about an invalid URL period and shows the current month', async () => {
      await open('/asamblea?from=2026-11-10&to=2026-11-01');
      const request = await op('AssemblyReport');
      expect(variablesOf(request)['from']).toMatch(/^\d{4}-\d{2}-01$/);
      replyData(request, assemblyData());
      await settle();
      expect(text()).toContain('Las fechas de la dirección no son válidas');
    });

    it('"Volver al panel" goes back to the summary with the same period', async () => {
      await openReport();
      const back = element('a.back');
      expect(back.getAttribute('href')).toBe('/resumen?from=2026-11-01&to=2026-11-18');
      back.click();
      await settle();
      expect(router.url).toBe('/resumen?from=2026-11-01&to=2026-11-18');
      expect(variablesOf(await op('ComplaintStats'))).toMatchObject({ from: '2026-11-01', to: '2026-11-18' });
    });
  });

  describe('sidebar', () => {
    it('marks Asamblea as the current page and keeps Resumen and Reclamos', async () => {
      await openReport();
      const links = Array.from(root().querySelectorAll<HTMLAnchorElement>('.sidebar nav a')).map((link) => link.textContent?.trim());
      expect(links).toEqual(['Resumen', 'Reclamos', 'Asamblea']);
      const current = root().querySelector('.sidebar nav a[aria-current="page"]');
      expect(current?.textContent?.trim()).toBe('Asamblea');
    });

    it('carries the period from the summary to the assembly report', async () => {
      await open('/resumen?from=2026-10-01&to=2026-10-31');
      await op('ComplaintStats');
      await settle();
      const link = element('.sidebar nav a[href^="/asamblea"]');
      expect(link.getAttribute('href')).toBe('/asamblea?from=2026-10-01&to=2026-10-31');
    });

    it('does not carry a period from screens that have none', async () => {
      await open('/reclamos');
      replyData(await op('ManagementCategories'), { categories: [] });
      replyData(await op('AdminComplaints'), { adminComplaints: { nodes: [], pageInfo: { hasNextPage: false, hasPreviousPage: false, startCursor: null, endCursor: null } } });
      await settle();
      expect(element('.sidebar nav a[href^="/asamblea"]').getAttribute('href')).toBe('/asamblea');
    });
  });
});
