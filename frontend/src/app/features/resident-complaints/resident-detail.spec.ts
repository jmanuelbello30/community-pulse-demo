import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { signal } from '@angular/core';
import { ComponentFixture, TestBed } from '@angular/core/testing';
import {
  operationNameOf,
  replyData,
  replyError,
  replyNetworkFailure,
  variablesOf,
} from '../../../testing/graphql-testing';
import { SessionIdentity } from '../../core/auth/session-identity';
import { SessionService } from '../../core/auth/session.service';
import { GraphqlOperationError } from '../../core/graphql/errors';
import { ResidentDetail } from './resident-api';
import { ResidentComplaintDetail, ResidentSupportSnapshot } from './resident-detail';
import { ResidentSanction } from './resident-sanction';

const PENDING_WARNING = 'Podrás apoyar este reclamo cuando se resuelva tu denuncia';
const PUBLIC_RESOLUTION = 'Se reparó la tubería del estacionamiento.';

describe('resident complaint detail', () => {
  let fixture: ComponentFixture<ResidentComplaintDetail>;
  let http: HttpTestingController;
  const user = signal<{ role: 'resident' } | null>(null);
  const blocked = signal(false);
  const observeError = vi.fn((error: unknown) => {
    if (error instanceof GraphqlOperationError && error.code === 'USER_SANCTIONED')
      blocked.set(true);
  });

  beforeEach(() => {
    blocked.set(false);
    user.set({ role: 'resident' });
    observeError.mockClear();
    TestBed.configureTestingModule({
      providers: [
        provideHttpClient(),
        provideHttpClientTesting(),
        { provide: SessionService, useValue: { user } },
        { provide: ResidentSanction, useValue: { blocked, observeError } },
      ],
    });
    http = TestBed.inject(HttpTestingController);
    TestBed.inject(SessionIdentity).establish('resident-test');
    fixture = TestBed.createComponent(ResidentComplaintDetail);
    fixture.componentRef.setInput('id', '11');
    fixture.detectChanges();
  });

  afterEach(() => {
    http.verify();
    TestBed.inject(SessionIdentity).clear();
  });

  const root = (): HTMLElement => fixture.nativeElement;
  const text = () => root().textContent;
  const confirmations = () =>
    root()
      .querySelector('[role="status"]')
      ?.textContent?.match(/Apoyo registrado/g) ?? [];
  function observeSupport() {
    const update = vi.fn<(support: ResidentSupportSnapshot) => void>();
    fixture.componentInstance.supportStateChange.subscribe(update);
    return update;
  }
  const operation = (name: string) =>
    http.expectOne((request) => operationNameOf(request.body) === name);
  function button(selector = '.primary'): HTMLButtonElement {
    const found = root().querySelector<HTMLButtonElement>(selector);
    if (!found) throw new Error(`Missing button ${selector}`);
    return found;
  }

  function show(viewerHasSupported = false, supportsCount = 8, viewerIsAuthor = false,
    hasPendingReports = false, viewerHasReported = false, viewerHasPendingReport = false,
    closure: Partial<Pick<ResidentDetail, 'status' | 'resolution'>> = {}): void {
    const request = operation('ResidentComplaintDetail');
    expect(variablesOf(request)).toEqual({ id: '11' });
    expect(request.request.body).toMatchObject({
      query: expect.stringMatching(/\bviewerHasPendingReport\b/),
    });
    expect(request.request.body).toMatchObject({ query: expect.stringMatching(/\bresolution\b/) });
    replyData(request, {
      complaint: {
        id: '11',
        title: 'Filtración en el estacionamiento',
        description: 'Cae agua.',
        status: 'IN_REVIEW',
        createdAt: '2026-11-10T12:00:00-03:00',
        category: { id: '2', name: 'Agua', slug: 'agua' },
        anonymous: true,
        author: { name: 'Private author', unit: '42' },
        supportsCount,
        viewerHasSupported,
        viewerIsAuthor,
        hasPendingReports,
        viewerHasReported,
        viewerHasPendingReport,
        resolution: null,
        ...closure,
      },
    });
    fixture.detectChanges();
  }

  function startSupport() {
    button().click();
    return operation('SupportComplaint');
  }

  function expectPendingBlock(): void {
    const action = button();
    expect(action.disabled).toBe(true);
    expect(action.textContent?.trim()).toBe('Apoyar');
    expect(text()?.split(PENDING_WARNING)).toHaveLength(2);
    const warningId = action.getAttribute('aria-describedby');
    expect(warningId && document.getElementById(warningId)?.textContent?.trim()).toBe(PENDING_WARNING);
  }

  it.each([
    { kind: 'a public explanation', resolution: PUBLIC_RESOLUTION, explanation: PUBLIC_RESOLUTION },
    { kind: 'a legacy fallback', resolution: null, explanation: 'No se registró una explicación para esta resolución' },
  ])('renders a read-only resolved detail with $kind', ({ resolution, explanation }) => {
    fixture.componentRef.setInput('page', true);
    show(false, 8, false, false, false, false, { status: 'RESOLVED', resolution });
    expect(root().querySelector('.resolution h2')?.textContent).toBe('Resolución');
    expect(root().querySelector('.resolution p')?.textContent).toBe(explanation);
    expect(text()).toContain('8 apoyos');
    expect(root().querySelector('.support button, .report button')).toBeNull();
    http.expectNone('/graphql');
  });

  it('suppresses duplicate submissions, waits for the server count, and focuses the confirmation', () => {
    const update = observeSupport();
    show();
    expect(root().querySelector('.resolution')).toBeNull();
    const action = button();
    action.focus();
    action.click();
    action.click();
    fixture.detectChanges();
    const request = operation('SupportComplaint');
    expect(variablesOf(request)).toEqual({ complaintId: '11' });
    http.expectNone('/graphql');
    expect(action.disabled).toBe(true);
    expect(action.textContent).toContain('Registrando apoyo…');
    expect(text()).toContain('8 apoyos');
    expect(confirmations()).toHaveLength(0);
    expect(update).not.toHaveBeenCalled();
    replyData(request, {
      supportComplaint: { complaint: { id: '11', supportsCount: 12, viewerHasSupported: true } },
    });
    fixture.detectChanges();
    expect(text()).toContain('12 apoyos');
    expect(text()).toContain('Ya apoyaste este reclamo');
    expect(document.activeElement?.textContent).toContain('Apoyo registrado');
    expect(confirmations()).toHaveLength(1);
    expect(update).toHaveBeenCalledExactlyOnceWith({
      id: '11',
      supportsCount: 12,
      viewerHasSupported: true,
      viewerIsAuthor: false,
    });

    blocked.set(true);
    fixture.detectChanges();
    expect(confirmations()).toHaveLength(1);
    expect(root().querySelector('.support button')).toBeNull();

    fixture.componentRef.setInput('id', '12');
    fixture.detectChanges();
    expect(text()).not.toContain('Apoyo registrado');
    replyError(operation('ResidentComplaintDetail'), 'NOT_FOUND');
  });

  it('does not send a mutation for an already-supported anonymous complaint', () => {
    const update = observeSupport();
    show(true, 1, false, true, true, true);
    expect(text()).toContain('1 apoyo');
    expect(text()).toContain('Ya apoyaste este reclamo');
    expect(text()).not.toContain(PENDING_WARNING);
    expect(confirmations()).toHaveLength(0);
    expect(update).not.toHaveBeenCalled();
    expect(text()).toContain('Publicación anónima');
    expect(text()).not.toContain('Private author');
    expect(root().querySelector('.support button')).toBeNull();
    http.expectNone('/graphql');
  });

  it('blocks only the reporter and rechecks the restriction without resending a support', () => {
    show(false, 8, false, true, true, true);
    expectPendingBlock();
    button().dispatchEvent(new MouseEvent('click', { bubbles: true }));
    http.expectNone('/graphql');

    const check = button('.check');
    expect(check.textContent?.trim()).toBe('Comprobar estado de mi denuncia');
    check.click();
    check.click();
    replyNetworkFailure(operation('ResidentComplaintDetail'));
    fixture.detectChanges();
    expectPendingBlock();
    expect(text()).toContain('No pudimos comprobar el estado de tu denuncia');
    http.expectNone('/graphql');

    button('.check').click();
    show(false, 9, false, true, true, true);
    expectPendingBlock();
    expect(text()).not.toContain('No pudimos comprobar el estado');

    button('.check').click();
    show(false, 10, false, true, true, false);
    expect(button().disabled).toBe(false);
    expect(text()).toContain('10 apoyos');
    expect(text()).not.toContain(PENDING_WARNING);
    expect(text()).toContain('Puedes apoyar este reclamo');
    expect(document.getElementById(button().getAttribute('aria-describedby') ?? '')?.textContent).toContain('La administración está revisando la denuncia');
    expect(root().querySelector('.check')).toBeNull();
    http.expectNone('/graphql');
  });

  it('treats PENDING_OWN_REPORT as a definite rejection of a stale support action', () => {
    const update = observeSupport();
    show(false, 8, false, true);
    expect(button().disabled).toBe(false);
    expect(text()).toContain('Puedes apoyar este reclamo');
    replyError(startSupport(), 'PENDING_OWN_REPORT');
    fixture.detectChanges();
    expectPendingBlock();
    expect(text()).toContain('8 apoyos');
    expect(text()).not.toContain('No sabemos si tu apoyo quedó registrado');
    expect(update).not.toHaveBeenCalled();
    http.expectNone('/graphql');

    button('.check').click();
    show(false, 8, false, false, true);
    expect(button().disabled).toBe(false);
    http.expectNone('/graphql');
  });

  it('ignores a pending-report recheck after the session epoch changes', () => {
    show(false, 8, false, true, true, true);
    const update = observeSupport();
    button('.check').click();
    const old = operation('ResidentComplaintDetail');
    TestBed.inject(SessionIdentity).establish('new-resident-test');
    replyError(old, 'NOT_FOUND');
    fixture.detectChanges();
    expect(text()).not.toContain('Reclamo no disponible');
    expect(text()).not.toContain(PENDING_WARNING);
    expect(update).not.toHaveBeenCalled();
    show(false, 5, false, true);
    expect(button().disabled).toBe(false);
    expect(text()).toContain('5 apoyos');
  });

  it('shows ownership instead of a support action for its anonymous author', () => {
    show(false, 8, true);
    expect(text()).toContain('Tu reclamo');
    expect(text()).toContain('Publicación anónima');
    expect(text()).not.toContain('Private author');
    expect(root().querySelector('button')).toBeNull();
    http.expectNone('/graphql');
  });

  it('recognizes OWN_COMPLAINT without offering a check or announcing a support', () => {
    const update = observeSupport();
    show();
    replyError(startSupport(), 'OWN_COMPLAINT');
    fixture.detectChanges();
    expect(text()).toContain('Tu reclamo');
    expect(text()).toContain('8 apoyos');
    expect(confirmations()).toHaveLength(0);
    expect(root().querySelector('button')).toBeNull();
    expect(update).toHaveBeenCalledExactlyOnceWith({
      id: '11', supportsCount: 8, viewerIsAuthor: true, viewerHasSupported: false,
    });
    http.expectNone('/graphql');
  });

  it('only re-queries after uncertainty and confirms support using fresh detail', () => {
    const update = observeSupport();
    show();
    replyNetworkFailure(startSupport());
    fixture.detectChanges();
    expect(text()).toContain('No sabemos si tu apoyo quedó registrado');
    expect(text()).toContain('8 apoyos');
    expect(root().querySelector('.primary')).toBeNull();
    http.expectNone('/graphql');
    button('.check').click();
    button('.check').click();
    show(true, 10);
    expect(text()).toContain('10 apoyos');
    expect(text()).toContain('Ya apoyaste este reclamo');
    expect(confirmations()).toHaveLength(1);
    expect(update).toHaveBeenCalledExactlyOnceWith({
      id: '11',
      supportsCount: 10,
      viewerHasSupported: true,
      viewerIsAuthor: false,
    });
    http.expectNone('/graphql');
  });

  it('reports when the modal must stay open and still permits a status check during a restriction', () => {
    show();
    const busy = vi.fn<(value: boolean) => void>();
    fixture.componentInstance.busyChange.subscribe(busy);
    const support = startSupport();
    fixture.detectChanges();
    expect(busy).toHaveBeenLastCalledWith(true);
    replyNetworkFailure(support);
    blocked.set(true);
    fixture.detectChanges();
    expect(busy).toHaveBeenLastCalledWith(false);
    button('.check').click();
    fixture.detectChanges();
    expect(busy).toHaveBeenLastCalledWith(true);
    show(false, 9);
    expect(busy).toHaveBeenLastCalledWith(false);
    expect(button().disabled).toBe(true);
    expect(text()).not.toContain('puedes volver a apoyar');
    http.expectNone('/graphql');
  });

  it('keeps failed checks uncertain and only allows a manual resend after a negative check', () => {
    const update = observeSupport();
    show();
    replyData(startSupport(), { supportComplaint: { complaint: {} } });
    fixture.detectChanges();
    button('.check').click();
    replyNetworkFailure(operation('ResidentComplaintDetail'));
    fixture.detectChanges();
    expect(text()).toContain('No pudimos comprobar el estado');
    expect(update).not.toHaveBeenCalled();
    expect(root().querySelector('.primary')).toBeNull();
    button('.check').click();
    show(false, 9);
    expect(text()).toContain('Tu apoyo todavía no está confirmado');
    expect(text()).toContain('El envío anterior todavía podría estar en curso');
    expect(text()).toContain('9 apoyos');
    expect(confirmations()).toHaveLength(0);
    expect(update).toHaveBeenCalledExactlyOnceWith({
      id: '11',
      supportsCount: 9,
      viewerHasSupported: false,
      viewerIsAuthor: false,
    });
    http.expectNone('/graphql');
    replyError(startSupport(), 'NOT_FOUND');
    fixture.detectChanges();
    expect(text()).toContain('Reclamo no disponible');
    expect(text()).not.toContain('Filtración');
  });

  it('does not trust a mutation or status check returned for a different complaint', () => {
    const update = observeSupport();
    show();
    replyData(startSupport(), {
      supportComplaint: { complaint: { id: '99', supportsCount: 20, viewerHasSupported: true } },
    });
    fixture.detectChanges();
    button('.check').click();
    replyData(operation('ResidentComplaintDetail'), {
      complaint: {
        id: '99',
        title: 'Otro reclamo',
        description: 'Cae agua.',
        status: 'IN_REVIEW',
        createdAt: '2026-11-10T12:00:00-03:00',
        category: { id: '2', name: 'Agua', slug: 'agua' },
        anonymous: true,
        author: null,
        supportsCount: 20,
        viewerHasSupported: true,
        viewerIsAuthor: false,
        hasPendingReports: false,
        viewerHasReported: false,
        viewerHasPendingReport: false,
        resolution: null,
      },
    });
    fixture.detectChanges();
    expect(text()).toContain('8 apoyos');
    expect(text()).toContain('No pudimos comprobar el estado');
    expect(confirmations()).toHaveLength(0);
    expect(update).not.toHaveBeenCalled();
  });

  it('blocks support without blocking reads and observes a server sanction without re-querying', () => {
    blocked.set(true);
    show();
    expect(button().disabled).toBe(true);
    button().click();
    http.expectNone('/graphql');
    blocked.set(false);
    fixture.detectChanges();
    replyError(startSupport(), 'USER_SANCTIONED');
    fixture.detectChanges();
    expect(observeError).toHaveBeenCalledWith(expect.objectContaining({ code: 'USER_SANCTIONED' }));
    expect(button().disabled).toBe(true);
    expect(text()).toContain('restricción temporal');
    expect(text()).toContain('8 apoyos');
    expect(root().querySelector('.check')).toBeNull();
    http.expectNone('/graphql');
  });

  it('ignores old-session mutation errors and clears the previous detail', () => {
    show();
    const old = startSupport();
    TestBed.inject(SessionIdentity).clear();
    user.set(null);
    replyError(old, 'USER_SANCTIONED');
    fixture.detectChanges();
    expect(observeError).not.toHaveBeenCalled();
    expect(text()).not.toContain('Filtración');
  });

  it('cancels pending work when the selected id changes or the detail closes', () => {
    show();
    const old = startSupport();
    fixture.componentRef.setInput('id', '12');
    fixture.detectChanges();
    expect(old.cancelled).toBe(true);
    const next = operation('ResidentComplaintDetail');
    expect(variablesOf(next)).toEqual({ id: '12' });
    fixture.destroy();
    expect(next.cancelled).toBe(true);
  });

  function selectReason(reason: string): HTMLSelectElement {
    const select = root().querySelector<HTMLSelectElement>('.report select');
    if (!select) throw new Error('Missing report reason');
    select.value = reason;
    select.dispatchEvent(new Event('change', { bubbles: true }));
    fixture.detectChanges();
    return select;
  }

  function startReport(reason = 'MISUSE') {
    button('.report button').click();
    fixture.detectChanges();
    selectReason(reason);
    const submit = button('.report button[type="submit"]');
    submit.focus();
    submit.click();
    submit.click();
    fixture.detectChanges();
    return operation('ReportComplaint');
  }

  it.each(['support', 'report'] as const)('refreshes a stale %s after closure without replaying it', (action) => {
    show();
    replyError(action === 'support' ? startSupport() : startReport(), 'COMPLAINT_RESOLVED');
    fixture.detectChanges();
    const notice = root().querySelector('[role="status"]');
    expect(notice?.textContent).toContain('El reclamo ya está resuelto. No se registró la acción solicitada.');
    expect(document.activeElement).toBe(notice);
    expect(text()).toContain('Cargando reclamo');

    show(false, 12, false, false, false, false, { status: 'RESOLVED', resolution: PUBLIC_RESOLUTION });
    expect(text()).toContain(PUBLIC_RESOLUTION);
    expect(text()).toContain('12 apoyos');
    expect(text()).not.toMatch(/Apoyo registrado|Denuncia enviada|No sabemos si/);
    expect(root().querySelector('.support button, .report button, .report form')).toBeNull();
    http.expectNone('/graphql');
  });

  it('opens a labeled inline form and restores focus to the trigger on cancel', () => {
    show();
    const action = button('.report button');
    action.focus();
    action.click();
    fixture.detectChanges();
    const form = root().querySelector<HTMLFormElement>('form[aria-label="Denunciar reclamo"]');
    const select = form?.querySelector('select');
    if (!form || !select) throw new Error('Missing labeled report form or reason');
    expect(form.closest('.report')?.previousElementSibling?.textContent).toContain('Apoyo comunitario');
    expect(select.labels?.item(0)?.firstElementChild?.textContent).toBe('Motivo de la denuncia');
    expect(select.required).toBe(true);
    expect(select.value).toBe('');
    expect(document.activeElement).toBe(select);
    const submit = button('.report button[type="submit"]');
    expect(submit.textContent?.trim()).toBe('Enviar denuncia');
    expect(submit.disabled).toBe(true);
    selectReason('INAPPROPRIATE_LANGUAGE');
    expect(submit.disabled).toBe(false);
    const cancel = button('.report button[type="button"]');
    expect(cancel.textContent?.trim()).toBe('Cancelar');
    cancel.focus();
    cancel.click();
    fixture.detectChanges();
    expect(form.isConnected).toBe(false);
    const restoredAction = button('.report button');
    expect(restoredAction.textContent?.trim()).toBe('Denunciar reclamo');
    expect(document.activeElement).toBe(restoredAction);
    restoredAction.click();
    fixture.detectChanges();
    expect(root().querySelector<HTMLSelectElement>('.report select')?.value).toBe('');
    expect(button('.report button[type="submit"]').disabled).toBe(true);
    http.expectNone('/graphql');
  });

  it('announces the pending and confirmed report on the same focus target, even during a sanction', () => {
    blocked.set(true);
    show();
    const update = vi.fn();
    fixture.componentInstance.reportStateChange.subscribe(update);
    const request = startReport('INAPPROPRIATE_LANGUAGE');
    expect(variablesOf(request)).toEqual({ complaintId: '11', reason: 'INAPPROPRIATE_LANGUAGE' });
    expect(request.request.body).toMatchObject({ query: expect.stringMatching(/\bviewerHasPendingReport\b/) });
    http.expectNone('/graphql');
    const feedback = root().querySelector('.report [role="status"]');
    expect(feedback?.textContent?.trim()).toBe('Enviando denuncia…');
    expect(document.activeElement).toBe(feedback);
    const complaint = { id: '11', hasPendingReports: true, viewerHasReported: true };
    replyData(request, { reportComplaint: { complaint: { ...complaint, viewerHasPendingReport: true } } });
    fixture.detectChanges();
    expect(feedback?.textContent?.trim()).toBe('Denuncia enviada');
    expect(text()?.match(/Denuncia enviada/g)).toHaveLength(1);
    expect(text()).toContain('Reclamo denunciado');
    expectPendingBlock();
    expect(document.activeElement).toBe(feedback);
    expect(update).toHaveBeenCalledExactlyOnceWith(complaint);
  });

  it('uses fresh detail after an uncertain report, including the current support count', () => {
    show(false, 8, false, true);
    expect(button().disabled).toBe(false);
    expect(text()).not.toContain(PENDING_WARNING);
    replyNetworkFailure(startReport());
    fixture.detectChanges();
    expect(text()).not.toContain('Denuncia enviada');
    expect(text()).not.toContain('Denunciar reclamo');
    const check = button('.report button');
    check.click();
    check.click();
    replyNetworkFailure(operation('ResidentComplaintDetail'));
    fixture.detectChanges();
    expect(text()).toContain('No pudimos comprobar el estado');
    button('.report button').click();
    show(false, 99, false, true, true, true);
    expect(text()).toContain('Denuncia enviada');
    expect(text()).toContain('99 apoyos');
    expectPendingBlock();
    http.expectNone('/graphql');
  });

  it('shows previous reporting without a success announcement or duplicate action', () => {
    show(false, 8, false, false, true);
    expect(text()).toContain('Ya denunciaste este reclamo');
    expect(text()).not.toContain('Reclamo denunciado');
    expect(text()).not.toContain('Denuncia enviada');
    expect(root().querySelector('.report button')).toBeNull();
  });

  it('ignores a report response from a previous session', () => {
    show();
    const request = startReport();
    const update = vi.fn();
    fixture.componentInstance.reportStateChange.subscribe(update);
    TestBed.inject(SessionIdentity).clear();
    user.set(null);
    replyData(request, { reportComplaint: {
      complaint: { id: '11', hasPendingReports: true, viewerHasReported: true, viewerHasPendingReport: true },
    } });
    fixture.detectChanges();
    expect(update).not.toHaveBeenCalled();
    expect(text()).not.toContain('Denuncia enviada');
  });
});
