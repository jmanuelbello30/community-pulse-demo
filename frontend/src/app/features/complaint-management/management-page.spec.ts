import { provideHttpClient, withInterceptors } from '@angular/common/http';
import { HttpTestingController, TestRequest, provideHttpClientTesting } from '@angular/common/http/testing';
import { TestBed } from '@angular/core/testing';
import { Router, provideRouter } from '@angular/router';
import { RouterTestingHarness } from '@angular/router/testing';
import { routes } from '../../app.routes';
import { authInterceptor } from '../../core/graphql/auth.interceptor';
import {
  expectOperation,
  pending,
  replyData,
  replyError,
  replyNetworkFailure,
  userData,
  variablesOf,
} from '../../../testing/graphql-testing';
import {
  category,
  changeNode,
  complaintFields,
  detailData,
  hiddenFields,
  listData,
  listNode,
  reportNode,
  reportPage,
  resolvePayload,
  statusPayload,
} from './management-test-fixtures';

const TOKEN_KEY = 'community-pulse.session-token';

describe('complaint management screen', () => {
  let http: HttpTestingController;
  let harness: RouterTestingHarness;
  let router: Router;

  beforeEach(async () => {
    sessionStorage.clear();
    sessionStorage.setItem(TOKEN_KEY, 'stored');
    TestBed.configureTestingModule({
      providers: [
        provideRouter(routes),
        provideHttpClient(withInterceptors([authInterceptor])),
        provideHttpClientTesting(),
      ],
    });
    http = TestBed.inject(HttpTestingController);
    router = TestBed.inject(Router);
    harness = await RouterTestingHarness.create();
  });

  afterEach(() => http.verify());

  const op = (name: string): Promise<TestRequest> => vi.waitFor(() => expectOperation(http, name));

  async function settle(): Promise<void> {
    await new Promise<void>((resolve) => setTimeout(resolve));
    harness.detectChanges();
    await harness.fixture.whenStable();
  }

  /** Renders without waiting for the router: a navigation held by the guard keeps the app unstable. */
  async function tick(): Promise<void> {
    await new Promise<void>((resolve) => setTimeout(resolve, 10));
    harness.detectChanges();
  }

  const root = (): HTMLElement => harness.fixture.nativeElement;

  function element(selector: string): HTMLElement {
    const found = root().querySelector<HTMLElement>(selector);
    if (found === null) {
      throw new Error(`Missing ${selector}`);
    }
    return found;
  }

  function select(id: string, value: string): void {
    const control = element(`#${id}`);
    if (!(control instanceof HTMLSelectElement)) {
      throw new Error(`#${id} is not a select`);
    }
    control.value = value;
    control.dispatchEvent(new Event('change'));
  }

  function type(id: string, value: string): void {
    const control = element(`#${id}`);
    if (!(control instanceof HTMLTextAreaElement)) {
      throw new Error(`#${id} is not a textarea`);
    }
    control.value = value;
    control.dispatchEvent(new Event('input'));
  }

  function buttonLabelled(label: string): HTMLButtonElement {
    const found = Array.from(root().querySelectorAll('button')).find((button) => button.textContent?.includes(label));
    if (found === undefined) {
      throw new Error(`No button "${label}"`);
    }
    return found;
  }

  function card(id: string): HTMLElement {
    return element(`a.card[href*="/reclamos/${id}"]`);
  }

  /** Opens `url` as an administrator and answers the session check. */
  async function open(url: string, role: 'admin' | 'resident' = 'admin'): Promise<void> {
    const navigation = harness.navigateByUrl(url);
    replyData(await op('Me'), { me: userData(role) });
    await navigation;
    await settle();
  }

  async function answerList(nodes: Record<string, unknown>[], info: Record<string, unknown> = {}): Promise<TestRequest> {
    const request = await op('AdminComplaints');
    replyData(request, listData(nodes, info));
    await settle();
    return request;
  }

  async function openList(url = '/reclamos', nodes = [listNode('11'), listNode('12', { hidden: true })]): Promise<void> {
    await open(url);
    replyData(await op('ManagementCategories'), { categories: [category('1', 'Agua', 'agua'), category('2', 'Luz', 'luz')] });
    await answerList(nodes);
  }

  async function answerDetail(overrides: Record<string, unknown> = {}): Promise<void> {
    replyData(await op('AdminComplaintDetail'), detailData(overrides, [changeNode('1')]));
    await settle();
  }

  it('sends a resident to the screen without access instead of the management list', async () => {
    await open('/reclamos', 'resident');
    expect(router.url).toBe('/sin-acceso');
    expect(pending(http, 'AdminComplaints')).toHaveLength(0);
  });

  it('shows compact cards without description or author, and a placeholder without selection', async () => {
    await openList();
    expect(root().querySelectorAll('a.card')).toHaveLength(2);
    expect(card('11').textContent).toContain('Reclamo 11');
    expect(card('12').textContent).toContain('Oculto');
    expect(root().textContent).toContain('Selecciona un reclamo');
    expect(root().textContent).not.toContain('Cae agua');
    expect(root().querySelector('.sidebar a[href="/reclamos"]')).not.toBeNull();
  });

  it('selects a complaint through the URL and keeps filters and page', async () => {
    await openList('/reclamos?status=new&after=c20');
    card('11').click();
    await settle();
    expect(router.url).toBe('/reclamos/11?status=new&after=c20');
    const request = await op('AdminComplaintDetail');
    expect(variablesOf(request)).toEqual({ id: '11', first: 10 });
    replyData(request, detailData({ id: '11' }, [changeNode('1')]));
    await settle();
    expect(card('11').getAttribute('aria-current')).toBe('true');
    expect(root().textContent).toContain('Cae agua sobre los puestos 14 y 15.');
    expect(root().textContent).toContain('Ana Morales (A-101)');
  });

  it('resets cursor and selection when a filter changes', async () => {
    await openList('/reclamos/11?status=new&after=c20');
    await answerDetail({ id: '11' });
    select('filter-visibility', 'hidden');
    await settle();
    expect(router.url).toBe('/reclamos?status=new&visibility=hidden');
    const request = await op('AdminComplaints');
    const variables = variablesOf(request);
    expect(variables).toMatchObject({ status: 'NEW', visibility: 'HIDDEN', first: 20 });
    expect(variables['after']).toBeUndefined();
    replyData(request, listData([]));
    await settle();
    expect(root().textContent).toContain('Ningún reclamo coincide');
  });

  it('clears filters from the empty state', async () => {
    await openList('/reclamos?status=resolved', []);
    buttonLabelled('Limpiar filtros').click();
    await settle();
    expect(router.url).toBe('/reclamos');
    await answerList([listNode('1')]);
  });

  it('filters pending reports through the URL and removes a resolved item without closing its detail', async () => {
    await openList('/reclamos?status=new&after=c20');
    select('filter-reports', 'pending');
    await settle();
    expect(router.url).toBe('/reclamos?status=new&reports=pending');
    const list = await answerList([listNode('11', { hasPendingReports: true })]);
    expect(variablesOf(list)).toEqual({ status: 'NEW', visibility: 'ALL', hasPendingReports: true, first: 20 });
    expect(card('11').textContent).toContain('Denuncia pendiente');
    card('11').click();
    await settle();
    await answerDetail({ id: '11', hasPendingReports: true, reports: reportPage([reportNode('30')]) });
    expect(root().querySelectorAll('.report-flag')).toHaveLength(2);
    expect(element('#report-title-0').textContent).toContain('Uso indebido');
    expect(root().querySelector('time[datetime="2026-11-15T09:30:00-03:00"]')).not.toBeNull();

    const dismiss = buttonLabelled('Descartar');
    dismiss.click();
    await settle();
    expect(root().querySelector('[role="dialog"]')).toBeNull();
    expect(document.activeElement?.textContent).toContain('Cancelar');
    expect(pending(http, 'ResolveComplaintReport')).toHaveLength(0);
    document.activeElement?.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
    await settle();
    expect(document.activeElement).toBe(dismiss);
    dismiss.click();
    await settle();
    buttonLabelled('Sí, descartar denuncia').click();
    const resolution = await op('ResolveComplaintReport');
    expect(variablesOf(resolution)).toEqual({ reportId: '30', decision: 'DISMISS' });
    const resolvedAt = '2026-11-16T10:00:00-03:00';
    replyData(resolution, resolvePayload({ id: '11' }, reportNode('30', { status: 'DISMISSED', resolvedAt })));
    await answerList([]);
    expect(root().querySelector('a.card')).toBeNull();
    expect(root().querySelector('.report-flag')).toBeNull();
    expect(root().textContent).toContain('Este reclamo ya no coincide con los filtros');
    expect(root().textContent).toContain('Descartada');
    expect(root().querySelector(`time[datetime="${resolvedAt}"]`)).not.toBeNull();
    expect(router.url).toBe('/reclamos/11?status=new&reports=pending');
  });

  it('offers a reachable read-only check in the uncertainty feedback after confirming a report', async () => {
    await openList('/reclamos/11');
    await answerDetail({ id: '11', hasPendingReports: true, reports: reportPage([reportNode('30')]) });
    buttonLabelled('Confirmar y ocultar').click();
    await settle();
    buttonLabelled('Sí, confirmar y ocultar').click();
    const request = await op('ResolveComplaintReport');
    expect(variablesOf(request)).toEqual({ reportId: '30', decision: 'UPHOLD_AND_HIDE' });
    replyNetworkFailure(request);
    await settle();
    expect(document.activeElement?.id).toBe('uncertain-title');
    expect(root().querySelector('[role="dialog"]')).toBeNull();
    expect(buttonLabelled('Confirmar y ocultar').disabled).toBe(true);
    const check = buttonLabelled('Comprobar estado actual');
    expect(check.closest('[aria-labelledby="uncertain-title"]')).not.toBeNull();
    expect(check.disabled).toBe(false);
    expect(pending(http, 'AdminComplaintDetail')).toHaveLength(0);
    check.click();
    await answerDetail({ id: '11', ...hiddenFields(), reports: reportPage([reportNode('30', { status: 'UPHELD' })]) });
    await answerList([listNode('11', { hidden: true })]);
    expect(root().textContent).toContain('No podemos saber si la resolvió el envío anterior u otra acción');
    expect(root().textContent).toContain('Reclamo oculto');
    expect(pending(http, 'ResolveComplaintReport')).toHaveLength(0);
  });

  it('pages with Siguiente and Anterior using the server cursors', async () => {
    await open('/reclamos');
    replyData(await op('ManagementCategories'), { categories: [category()] });
    await answerList([listNode('1')], { hasNextPage: true, endCursor: 'c20' });
    buttonLabelled('Siguiente').click();
    await settle();
    expect(router.url).toBe('/reclamos?after=c20');
    await answerList([listNode('2')], { hasPreviousPage: true, startCursor: 'c21' });
    buttonLabelled('Anterior').click();
    await settle();
    expect(router.url).toBe('/reclamos?before=c21');
    const request = await op('AdminComplaints');
    expect(variablesOf(request)).toMatchObject({ last: 20, before: 'c21' });
    replyData(request, listData([listNode('1')]));
    await settle();
  });

  it('corrects the URL when an empty page is recovered, keeping the filters', async () => {
    await open('/reclamos?status=new&after=c40');
    replyData(await op('ManagementCategories'), { categories: [category()] });
    replyData(await op('AdminComplaints'), listData([]));
    await settle();
    await answerList([listNode('7')]);
    expect(router.url).toBe('/reclamos?status=new&before=c40');
    expect(root().textContent).toContain('Mostramos la más cercana');
    expect(pending(http, 'AdminComplaints')).toHaveLength(0);
  });

  it('removes a complaint that left the filter by reading the page again, and keeps its detail open with a notice', async () => {
    await openList('/reclamos/11?status=new', [listNode('11'), listNode('13')]);
    await answerDetail({ id: '11' });
    select('status', 'IN_REVIEW');
    await settle();
    buttonLabelled('Guardar cambio de estado').click();
    await settle();
    expect(root().textContent).not.toContain('Estado actualizado');
    replyData(await op('UpdateComplaintStatus'), statusPayload({ id: '11', status: 'IN_REVIEW' }, changeNode('2')));
    await settle();
    const refresh = await op('AdminComplaints');
    expect(variablesOf(refresh)).toMatchObject({ status: 'NEW', first: 20 });
    replyData(refresh, listData([listNode('13')]));
    replyData(await op('AdminComplaintDetail'), detailData({ id: '11', status: 'IN_REVIEW' }, [changeNode('1'), changeNode('2')]));
    await settle();
    expect(root().querySelectorAll('a.card')).toHaveLength(1);
    expect(root().textContent).toContain('Estado actualizado');
    expect(root().textContent).toContain('Este reclamo ya no coincide con los filtros del listado.');
    expect(router.url).toBe('/reclamos/11?status=new');
  });

  it('shows a public and final closure warning and requires a note only for closure', async () => {
    await openList('/reclamos/11');
    await answerDetail({ id: '11' });
    expect(element('label[for="note"]').textContent).toContain('opcional');
    expect(root().querySelector('#closure-warning')).toBeNull();

    select('status', 'RESOLVED');
    await settle();
    expect(element('label[for="note"]').textContent).toContain('obligatoria');
    expect(element('#closure-warning').textContent).toContain('El cierre es definitivo');
    expect(element('#closure-warning').textContent).toContain('visible para los residentes');
    expect(element('#note').hasAttribute('required')).toBe(true);
    expect(element('#note-error').textContent).toContain('nota de cierre');
    expect(buttonLabelled('Guardar cambio de estado').disabled).toBe(true);

    type('note', '  ');
    await settle();
    expect(buttonLabelled('Guardar cambio de estado').disabled).toBe(true);
    select('status', 'IN_REVIEW');
    await settle();
    expect(root().querySelector('#closure-warning')).toBeNull();
    expect(element('#note').hasAttribute('required')).toBe(false);
    expect(buttonLabelled('Guardar cambio de estado').disabled).toBe(false);
  });

  it('refreshes a concurrent closure without resending and keeps moderation available', async () => {
    await openList('/reclamos/11');
    await answerDetail({ id: '11' });
    select('status', 'IN_REVIEW');
    await settle();
    buttonLabelled('Guardar cambio de estado').click();
    replyError(await op('UpdateComplaintStatus'), 'COMPLAINT_RESOLVED');
    const change = changeNode('2', { toStatus: 'RESOLVED', note: 'Reparación terminada.' });
    replyData(await op('AdminComplaintDetail'), detailData({
      id: '11', status: 'RESOLVED', hasPendingReports: true, reports: reportPage([reportNode('30')]),
    }, [change]));
    await answerList([listNode('11', { status: 'RESOLVED', hasPendingReports: true })]);

    expect(root().querySelector('#status')).toBeNull();
    expect(root().querySelector('#note')).toBeNull();
    expect(root().textContent).toContain('El reclamo ya había sido resuelto');
    expect(root().textContent).toContain('Reparación terminada.');
    expect(buttonLabelled('Ocultar reclamo').disabled).toBe(false);
    expect(buttonLabelled('Descartar').disabled).toBe(false);
    expect(pending(http, 'UpdateComplaintStatus')).toHaveLength(0);
    expect(router.url).toBe('/reclamos/11');
  });

  it('hides a resolved complaint only after explicit confirmation without offering to reopen it', async () => {
    await openList('/reclamos/11');
    await answerDetail({ id: '11', status: 'RESOLVED' });
    expect(root().querySelector('#status')).toBeNull();
    buttonLabelled('Ocultar reclamo').click();
    await settle();
    expect(root().textContent).toContain('seguirá disponible en la gestión administrativa');
    expect(root().textContent).toContain('estadísticas históricas de participación conservan sus eventos');
    expect(pending(http, 'HideComplaint')).toHaveLength(0);
    type('reason', 'Contenido repetido');
    element('.dialog-form').dispatchEvent(new Event('submit'));
    await settle();
    replyData(await op('HideComplaint'), {
      hideComplaint: { complaint: complaintFields({ id: '11', status: 'RESOLVED', ...hiddenFields() }) },
    });
    await settle();
    await answerList([listNode('11', { status: 'RESOLVED', hidden: true })]);
    expect(root().querySelector('[role="dialog"]')).toBeNull();
    expect(root().textContent).toContain('Reclamo oculto');
    expect(root().textContent).toContain('Contenido repetido');
    expect(document.activeElement?.textContent).toContain('Restaurar reclamo');
  });

  describe('unsaved work', () => {
    async function openWithDraft(url = '/reclamos/11?status=new'): Promise<void> {
      await openList(url, [listNode('11'), listNode('13')]);
      await answerDetail({ id: '11' });
      select('status', 'RESOLVED');
      await settle();
    }

    it('asks before opening another complaint, and staying keeps the draft', async () => {
      await openWithDraft();
      card('13').click();
      await tick();
      expect(root().textContent).toContain('Tienes cambios sin guardar');
      expect(router.url).toBe('/reclamos/11?status=new');
      buttonLabelled('Seguir aquí').click();
      await settle();
      expect(root().querySelector('[role="dialog"]')).toBeNull();
      expect(router.url).toBe('/reclamos/11?status=new');
      const status = element('#status');
      expect(status instanceof HTMLSelectElement && status.value).toBe('RESOLVED');
    });

    it('discards the draft and moves on when the user confirms', async () => {
      await openWithDraft();
      card('13').click();
      await tick();
      buttonLabelled('Salir y descartar').click();
      await settle();
      expect(router.url).toBe('/reclamos/13?status=new');
      replyData(await op('AdminComplaintDetail'), detailData({ id: '13' }));
      await settle();
      const status = element('#status');
      expect(status instanceof HTMLSelectElement && status.value).toBe('NEW');
    });

    it('also asks when filters or the page change while the component is reused', async () => {
      await openWithDraft();
      select('filter-status', 'in_progress');
      await tick();
      expect(root().textContent).toContain('Tienes cambios sin guardar');
      expect(router.url).toBe('/reclamos/11?status=new');
      buttonLabelled('Seguir aquí').click();
      await settle();
    });

    it('asks when leaving to another screen', async () => {
      await openWithDraft();
      const navigation = router.navigateByUrl('/resumen');
      await tick();
      expect(root().textContent).toContain('Tienes cambios sin guardar');
      buttonLabelled('Seguir aquí').click();
      await settle();
      expect(await navigation).toBe(false);
      expect(router.url).toBe('/reclamos/11?status=new');
    });

    it('closes the question with Escape, which means staying', async () => {
      await openWithDraft();
      card('13').click();
      await tick();
      document.activeElement?.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
      await settle();
      expect(root().querySelector('[role="dialog"]')).toBeNull();
      expect(router.url).toBe('/reclamos/11?status=new');
    });

    it('does not ask when nothing was typed or changed', async () => {
      await openList('/reclamos/11', [listNode('11'), listNode('13')]);
      await answerDetail({ id: '11' });
      card('13').click();
      await settle();
      expect(router.url).toBe('/reclamos/13');
      replyData(await op('AdminComplaintDetail'), detailData({ id: '13' }));
      await settle();
    });

    it('warns that leaving does not cancel a submission in flight', async () => {
      await openWithDraft();
      type('note', 'Reparación terminada.');
      await settle();
      buttonLabelled('Guardar cambio de estado').click();
      await settle();
      const submission = await op('UpdateComplaintStatus');
      card('13').click();
      await tick();
      expect(root().textContent).toContain('no cancela necesariamente la operación en el servidor');
      buttonLabelled('Seguir aquí').click();
      await settle();
      replyData(submission, statusPayload({ id: '11', status: 'RESOLVED' }, changeNode('2')));
      await settle();
      await answerList([listNode('11'), listNode('13')]);
      replyData(await op('AdminComplaintDetail'), detailData({ id: '11', status: 'RESOLVED' }, [changeNode('2')]));
      await settle();
      expect(root().querySelector('#status')).toBeNull();
    });
  });

  describe('coming from the summary detail', () => {
    it('offers the way back to the detail with the same period', async () => {
      await open('/resumen/reclamos/12?from=2026-11-01&to=2026-11-19');
      replyData(await op('Complaint'), {
        complaint: {
          id: '12',
          title: 'Filtración',
          description: 'Descripción',
          status: 'NEW',
          anonymous: false,
          supportsCount: 3,
          createdAt: '2026-11-12T15:00:00-03:00',
          category: category(),
          author: null,
        },
      });
      await settle();
      const link = element('a.manage');
      expect(link.textContent).toContain('Gestionar este reclamo');
      link.click();
      await settle();
      expect(router.url).toBe('/reclamos/12');

      replyData(await op('ManagementCategories'), { categories: [category()] });
      await answerList([listNode('12')]);
      await answerDetail({ id: '12' });
      const back = element('a.return');
      expect(back.textContent).toContain('Volver al detalle del resumen');
      back.click();
      await settle();
      expect(router.url).toBe('/resumen/reclamos/12?from=2026-11-01&to=2026-11-19');
      replyData(await op('Complaint'), {
        complaint: {
          id: '12',
          title: 'Filtración',
          description: 'Descripción',
          status: 'NEW',
          anonymous: false,
          supportsCount: 3,
          createdAt: '2026-11-12T15:00:00-03:00',
          category: category(),
          author: null,
        },
      });
      await settle();
    });

    it('offers no way back when opened directly', async () => {
      await openList();
      expect(root().querySelector('a.return')).toBeNull();
    });
  });
});
