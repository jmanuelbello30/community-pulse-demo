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
import { ResidentComplaintDetail } from './resident-detail';
import { ResidentSanction } from './resident-sanction';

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
  const operation = (name: string) =>
    http.expectOne((request) => operationNameOf(request.body) === name);
  function button(selector = '.primary'): HTMLButtonElement {
    const found = root().querySelector<HTMLButtonElement>(selector);
    if (!found) throw new Error(`Missing button ${selector}`);
    return found;
  }

  function show(viewerHasSupported = false, supportsCount = 8): void {
    const request = operation('ResidentComplaintDetail');
    expect(variablesOf(request)).toEqual({ id: '11' });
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
      },
    });
    fixture.detectChanges();
  }

  function startSupport() {
    button().click();
    return operation('SupportComplaint');
  }

  it('suppresses duplicate submissions, waits for the server count, and focuses the confirmation', () => {
    show();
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
    replyData(request, {
      supportComplaint: { complaint: { id: '11', supportsCount: 12, viewerHasSupported: true } },
    });
    fixture.detectChanges();
    expect(text()).toContain('12 apoyos');
    expect(text()).toContain('Ya apoyaste este reclamo');
    expect(document.activeElement?.textContent).toContain('Ya apoyaste este reclamo');
    expect(root().querySelector('button')).toBeNull();
  });

  it('does not send a mutation for an already-supported anonymous complaint', () => {
    show(true, 1);
    expect(text()).toContain('1 apoyo');
    expect(text()).toContain('Ya apoyaste este reclamo');
    expect(text()).toContain('Publicación anónima');
    expect(text()).not.toContain('Private author');
    expect(root().querySelector('button')).toBeNull();
    http.expectNone('/graphql');
  });

  it('only re-queries after uncertainty and confirms support using fresh detail', () => {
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
    show();
    replyData(startSupport(), { supportComplaint: { complaint: {} } });
    fixture.detectChanges();
    button('.check').click();
    replyNetworkFailure(operation('ResidentComplaintDetail'));
    fixture.detectChanges();
    expect(text()).toContain('No pudimos comprobar el estado');
    expect(root().querySelector('.primary')).toBeNull();
    button('.check').click();
    show(false, 9);
    expect(text()).toContain('Tu apoyo todavía no está confirmado');
    expect(text()).toContain('El envío anterior todavía podría estar en curso');
    expect(text()).toContain('9 apoyos');
    http.expectNone('/graphql');
    replyError(startSupport(), 'NOT_FOUND');
    fixture.detectChanges();
    expect(text()).toContain('Reclamo no disponible');
    expect(text()).not.toContain('Filtración');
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
});
