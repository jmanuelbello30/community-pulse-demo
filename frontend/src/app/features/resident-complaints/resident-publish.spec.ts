import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { signal } from '@angular/core';
import { ComponentFixture, TestBed } from '@angular/core/testing';
import { Router, provideRouter } from '@angular/router';
import { SessionService } from '../../core/auth/session.service';
import {
  expectOperation,
  pending,
  replyData,
  replyError,
  replyNetworkFailure,
  variablesOf,
} from '../../../testing/graphql-testing';
import { SessionIdentity } from '../../core/auth/session-identity';
import { GraphqlOperationError } from '../../core/graphql/errors';
import { ResidentCard, ResidentDetail } from './resident-api';
import { ResidentPublicationToast } from './resident-publication-toast';
import { ResidentPublishPage } from './resident-publish';
import { ResidentSanction } from './resident-sanction';

const WATER = { id: '1', name: 'Agua', slug: 'agua' };
const NOISE = { id: '2', name: 'Ruidos', slug: 'ruidos' };
const MATCH: ResidentCard = {
  id: '24',
  title: 'Filtración en el pasillo',
  description: 'Hay agua cerca de la salida.',
  status: 'IN_REVIEW',
  anonymous: true,
  supportsCount: 4,
  viewerHasSupported: false,
  hasPendingReports: false,
  viewerHasReported: false,
  viewerIsAuthor: false,
  createdAt: '2026-11-20T12:00:00-03:00',
  category: WATER,
  author: null,
};

function similarData(nodes: readonly ResidentCard[], cursor: string | null = null): object {
  return {
    similarComplaints: {
      nodes,
      pageInfo: {
        startCursor: null,
        endCursor: cursor,
        hasPreviousPage: false,
        hasNextPage: cursor !== null,
      },
    },
  };
}

describe('resident publication page', () => {
  let fixture: ComponentFixture<ResidentPublishPage>;
  let root: HTMLElement;
  let http: HttpTestingController;
  const blocked = signal(false);
  const observeError = vi.fn((error: unknown) => {
    if (error instanceof GraphqlOperationError && error.metadata.endsAt) blocked.set(true);
  });

  beforeEach(() => {
    blocked.set(false);
    observeError.mockClear();
    TestBed.configureTestingModule({
      providers: [
        provideRouter([]),
        provideHttpClient(),
        provideHttpClientTesting(),
        ResidentPublicationToast,
        { provide: SessionService, useValue: { user: signal({ role: 'resident' }) } },
        { provide: ResidentSanction, useValue: { blocked, observeError } },
      ],
    });
    http = TestBed.inject(HttpTestingController);
    fixture = TestBed.createComponent(ResidentPublishPage);
    root = fixture.nativeElement;
    fixture.detectChanges();
    replyData(expectOperation(http, 'ResidentCategories'), { categories: [WATER, NOISE] });
    fixture.detectChanges();
  });

  afterEach(() => {
    http.verify();
    vi.useRealTimers();
  });

  function element<T extends HTMLElement>(selector: string): T {
    const found = root.querySelector<T>(selector);
    if (!found) throw new Error(`Missing ${selector}`);
    return found;
  }

  function type(selector: string, value: string): void {
    const field = element<HTMLInputElement | HTMLTextAreaElement>(selector);
    field.value = value;
    field.dispatchEvent(new Event('input', { bubbles: true }));
  }

  function fillDraft(): void {
    type('#publish-title', '  Agua en el pasillo  ');
    type('#publish-description', '  Se observa una filtración desde ayer.  ');
    const category = element<HTMLSelectElement>('#publish-category');
    category.value = NOISE.id;
    category.dispatchEvent(new Event('change', { bubbles: true }));
    element<HTMLInputElement>('input[type="checkbox"]').click();
    fixture.detectChanges();
  }

  function submit(): void {
    element('form').dispatchEvent(new Event('submit', { bubbles: true, cancelable: true }));
    fixture.detectChanges();
  }

  function returnMatch(
    nodes: readonly ResidentCard[] = [MATCH],
    cursor: string | null = null,
  ): void {
    vi.advanceTimersByTime(350);
    replyData(expectOperation(http, 'SuggestedCategory'), { suggestedCategory: WATER });
    const request = expectOperation(http, 'SimilarComplaints');
    expect(request.request.body).toMatchObject({ query: expect.not.stringMatching(/\bviewerHasPendingReport\b/) });
    replyData(request, similarData(nodes, cursor));
    fixture.detectChanges();
  }

  function openReview(complaint: ResidentDetail = { ...MATCH, viewerHasPendingReport: false, resolution: null }): HTMLButtonElement {
    const opener = element<HTMLButtonElement>('.match button');
    opener.click();
    fixture.detectChanges();
    const request = expectOperation(http, 'ResidentComplaintDetail');
    expect(variablesOf(request)).toEqual({ id: complaint.id });
    replyData(request, { complaint });
    fixture.detectChanges();
    return opener;
  }

  function closeReview(): void {
    element('[data-autofocus]').click();
    fixture.detectChanges();
  }

  function startSupport() {
    element('[role="dialog"] .primary').click();
    fixture.detectChanges();
    return expectOperation(http, 'SupportComplaint');
  }

  it('keeps the whole draft and restores focus when closing a review', async () => {
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] });
    fillDraft();
    returnMatch();
    const review = openReview();
    await fixture.whenStable();

    expect(element('[role="dialog"]').textContent).toContain(MATCH.title);
    expect(element('.page').hasAttribute('inert')).toBe(true);
    expect(document.activeElement).toBe(element('[data-autofocus]'));
    document.activeElement?.dispatchEvent(
      new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }),
    );
    fixture.detectChanges();
    await fixture.whenStable();

    expect(root.querySelector('[role="dialog"]')).toBeNull();
    expect(element('.page').hasAttribute('inert')).toBe(false);
    expect(document.activeElement).toBe(review);
    expect(element<HTMLInputElement>('#publish-title').value).toBe('  Agua en el pasillo  ');
    expect(element<HTMLTextAreaElement>('#publish-description').value).toBe(
      '  Se observa una filtración desde ayer.  ',
    );
    expect(element<HTMLSelectElement>('#publish-category').value).toBe(NOISE.id);
    expect(element<HTMLInputElement>('input[type="checkbox"]').checked).toBe(true);
  });

  it('offers read-only review for an anonymous own match, without changing the draft', () => {
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] });
    const own = { ...MATCH, viewerIsAuthor: true };
    fillDraft();
    returnMatch([own, { ...MATCH, id: '25' }]);
    expect(element('.match .support-status').textContent?.trim()).toBe('Tu reclamo');
    expect(element('.match button').textContent?.trim()).toBe('Ver detalle');
    expect(root.querySelectorAll('.match button')[1]?.textContent?.trim()).toBe('Revisar para apoyar');
    openReview({ ...own, viewerHasPendingReport: false, resolution: null });
    expect(element('[role="dialog"]').textContent).toContain('Detalle del reclamo');
    expect(root.querySelector('[role="dialog"] .primary')).toBeNull();
    expect(root.querySelector('[role="dialog"] .report button')).toBeNull();
    closeReview();
    expect(element<HTMLInputElement>('#publish-title').value).toBe('  Agua en el pasillo  ');
    expect(element<HTMLSelectElement>('#publish-category').value).toBe(NOISE.id);
    expect(element<HTMLInputElement>('input[type="checkbox"]').checked).toBe(true);
    http.expectNone('/graphql');
  });

  it('offers Ver detalle for a resolved match and opens its read-only resolution dialog', () => {
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] });
    const resolved = { ...MATCH, status: 'RESOLVED' } satisfies ResidentCard;
    const resolution = 'Se reemplazó la tubería del pasillo.';
    fillDraft();
    returnMatch([resolved, { ...MATCH, id: '25' }]);
    expect(element('.match button').textContent?.trim()).toBe('Ver detalle');
    expect(root.querySelectorAll('.match button')[1]?.textContent?.trim()).toBe('Revisar para apoyar');

    const opener = openReview({ ...resolved, viewerHasPendingReport: false, resolution });
    const dialog = element('[role="dialog"]');
    expect(dialog.textContent).toContain(resolved.title);
    expect(dialog.querySelector('.resolution h4')?.textContent).toBe('Resolución');
    expect(dialog.querySelector('.resolution p')?.textContent).toBe(resolution);
    expect(dialog.querySelector('.support button, .report button')).toBeNull();
    closeReview();
    expect(root.querySelector('[role="dialog"]')).toBeNull();
    expect(document.activeElement).toBe(opener);
    http.expectNone('/graphql');
  });

  it('updates the similar card when Rails rejects a self-support attempt', () => {
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] });
    fillDraft();
    returnMatch();
    openReview();
    replyError(startSupport(), 'OWN_COMPLAINT');
    fixture.detectChanges();
    expect(root.querySelector('[role="dialog"] .primary')).toBeNull();
    closeReview();
    expect(element('.match .support-status').textContent?.trim()).toBe('Tu reclamo');
    expect(element('.match button').textContent?.trim()).toBe('Ver detalle');
    http.expectNone('/graphql');
  });

  it('patches only the supported match, preserves the draft and opener, and ignores duplicate stale results', () => {
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] });
    const other = { ...MATCH, id: '25', title: 'Otra filtración', supportsCount: 2 };
    fillDraft();
    returnMatch([MATCH, other], 'next');
    element('button.more').click();
    const stalePage = expectOperation(http, 'SimilarComplaints');
    const opener = openReview();
    const support = startSupport();
    closeReview();
    expect(root.querySelector('[role="dialog"]')).not.toBeNull();
    replyData(support, {
      supportComplaint: { complaint: { id: MATCH.id, supportsCount: 7, viewerHasSupported: true } },
    });
    fixture.detectChanges();
    expect(element('[role="dialog"] [role="status"]').textContent).toContain('Apoyo registrado');
    replyData(stalePage, similarData([MATCH, other]));
    closeReview();
    expect(element('.match cp-supports-chip').textContent).toContain('7 apoyos');
    expect(element('.match .supported').textContent?.trim()).toBe('Ya apoyaste');
    expect(root.querySelectorAll('.match .supported')).toHaveLength(1);
    expect(root.querySelectorAll('.match button')).toHaveLength(2);
    expect(opener.textContent).toContain('Ver detalle');
    expect(document.activeElement).toBe(opener);
    expect(element<HTMLInputElement>('#publish-title').value).toBe('  Agua en el pasillo  ');
    expect(root.textContent).not.toContain('Apoyo registrado');
    http.expectNone('/graphql');
  });

  it('reports inline, patches only the matching badge, and restores focus without changing the draft', () => {
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] });
    fillDraft();
    const other = { ...MATCH, id: '25', title: 'Otra filtración', supportsCount: 2 };
    returnMatch([MATCH, other]);
    const opener = openReview({ ...MATCH, supportsCount: 91, viewerHasSupported: true, viewerHasPendingReport: false, resolution: null });
    element('[role="dialog"] .report button').click();
    fixture.detectChanges();
    expect(root.querySelectorAll('[role="dialog"]')).toHaveLength(1);
    const reason = element<HTMLSelectElement>('[role="dialog"] .report select');
    reason.value = 'MISUSE';
    reason.dispatchEvent(new Event('change', { bubbles: true }));
    fixture.detectChanges();
    element('[role="dialog"] .report button[type="submit"]').click();
    fixture.detectChanges();
    const request = expectOperation(http, 'ReportComplaint');
    expect(variablesOf(request)).toEqual({ complaintId: MATCH.id, reason: 'MISUSE' });
    closeReview();
    expect(root.querySelector('[role="dialog"]')).not.toBeNull();
    replyData(request, { reportComplaint: { complaint: {
      id: MATCH.id, hasPendingReports: true, viewerHasReported: true, viewerHasPendingReport: true,
    } } });
    fixture.detectChanges();
    expect(element('[role="dialog"]').textContent).toContain('Denuncia enviada');
    closeReview();
    expect(document.activeElement).toBe(opener);
    expect(root.querySelectorAll('.match .report-badge')).toHaveLength(1);
    expect(element('.match .report-badge').closest('.match')?.textContent).toContain(MATCH.title);
    expect(element('.match .support-status').textContent?.trim()).toBe('Sin apoyar');
    expect(element('.match cp-supports-chip').textContent).toContain(`${MATCH.supportsCount} apoyos`);
    expect(element<HTMLInputElement>('#publish-title').value).toBe('  Agua en el pasillo  ');
    expect(element<HTMLTextAreaElement>('#publish-description').value).toBe('  Se observa una filtración desde ayer.  ');
    expect(element<HTMLSelectElement>('#publish-category').value).toBe(NOISE.id);
    expect(element<HTMLInputElement>('input[type="checkbox"]').checked).toBe(true);
    expect(root.textContent).not.toContain('Denuncia enviada');
    http.expectNone('/graphql');
  });

  it('lets a resident recheck a pending report without leaving the review or sending a support', () => {
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] });
    fillDraft();
    const card = { ...MATCH, hasPendingReports: true, viewerHasReported: true };
    returnMatch([card]);
    const opener = openReview({ ...card, viewerHasPendingReport: true, resolution: null });
    const dialog = element('[role="dialog"]');
    const action = element<HTMLButtonElement>('[role="dialog"] .support .primary');
    const warning = 'Podrás apoyar este reclamo cuando se resuelva tu denuncia';
    expect(action.disabled).toBe(true);
    expect(dialog.textContent).toContain(warning);
    expect(dialog.textContent).not.toContain('Puedes apoyar este reclamo.');
    element('[role="dialog"] .support .check').click();
    fixture.detectChanges();
    replyData(expectOperation(http, 'ResidentComplaintDetail'), {
      complaint: { ...card, viewerHasPendingReport: false, resolution: null },
    });
    fixture.detectChanges();
    expect(element('[role="dialog"]')).toBe(dialog);
    expect(action.disabled).toBe(false);
    expect(dialog.textContent).not.toContain(warning);
    expect(dialog.textContent).toContain('Puedes apoyar este reclamo.');
    closeReview();
    expect(document.activeElement).toBe(opener);
    expect(element<HTMLInputElement>('#publish-title').value).toBe('  Agua en el pasillo  ');
    expect(root.textContent).not.toContain(warning);
    http.expectNone('/graphql');
  });

  it('patches the server count on a negative explicit check without announcing success', () => {
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] });
    fillDraft();
    returnMatch();
    openReview();
    replyNetworkFailure(startSupport());
    fixture.detectChanges();
    element('[role="dialog"] .check').click();
    replyData(expectOperation(http, 'ResidentComplaintDetail'), {
      complaint: { ...MATCH, supportsCount: 8, viewerHasPendingReport: false, resolution: null },
    });
    fixture.detectChanges();
    expect(root.textContent).not.toContain('Apoyo registrado');
    closeReview();
    expect(element('.match cp-supports-chip').textContent).toContain('8 apoyos');
    expect(element('.match .support-status').textContent?.trim()).toBe('Sin apoyar');
    http.expectNone('/graphql');
  });

  it('refreshes unresolved support on close without replaying the mutation or moving focus', () => {
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] });
    fillDraft();
    returnMatch();
    const opener = openReview();
    replyNetworkFailure(startSupport());
    fixture.detectChanges();
    closeReview();
    expect(document.activeElement).toBe(opener);
    const refresh = expectOperation(http, 'ResidentComplaintDetail');
    expect(variablesOf(refresh)).toEqual({ id: MATCH.id });
    replyData(refresh, { complaint: { ...MATCH, supportsCount: 9, viewerHasSupported: true, viewerHasPendingReport: false, resolution: null } });
    fixture.detectChanges();
    expect(document.activeElement).toBe(opener);
    expect(element('.match cp-supports-chip').textContent).toContain('9 apoyos');
    expect(element('.match .supported').textContent?.trim()).toBe('Ya apoyaste');
    expect(root.textContent).not.toContain('Apoyo registrado');
    http.expectNone('/graphql');
  });

  it('cancels an older close refresh when a reopened dialog confirms support', () => {
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] });
    fillDraft();
    returnMatch();
    openReview();
    replyNetworkFailure(startSupport());
    fixture.detectChanges();
    closeReview();
    const staleRefresh = expectOperation(http, 'ResidentComplaintDetail');
    openReview();
    replyData(startSupport(), {
      supportComplaint: {
        complaint: { id: MATCH.id, supportsCount: 10, viewerHasSupported: true },
      },
    });
    fixture.detectChanges();
    closeReview();
    expect(staleRefresh.cancelled).toBe(true);
    expect(element('.match cp-supports-chip').textContent).toContain('10 apoyos');
    http.expectNone('/graphql');
  });

  it('invalidates displayed results immediately and cancels in-flight lookups and pagination', () => {
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] });
    type('#publish-title', 'Agua');
    vi.advanceTimersByTime(349);
    expect(pending(http, 'SuggestedCategory')).toHaveLength(0);
    vi.advanceTimersByTime(1);
    const oldSuggestion = expectOperation(http, 'SuggestedCategory');
    const oldMatches = expectOperation(http, 'SimilarComplaints');
    type('#publish-title', 'Filtración');
    expect(oldSuggestion.cancelled).toBe(true);
    expect(oldMatches.cancelled).toBe(true);

    vi.advanceTimersByTime(350);
    replyData(expectOperation(http, 'SuggestedCategory'), { suggestedCategory: WATER });
    replyData(expectOperation(http, 'SimilarComplaints'), similarData([MATCH], 'next'));
    fixture.detectChanges();
    expect(root.textContent).toContain('Usar sugerencia');
    expect(root.textContent).toContain(MATCH.title);
    element('button.more').click();
    const oldPage = expectOperation(http, 'SimilarComplaints');
    expect(variablesOf(oldPage)).toEqual({ text: 'Filtración', after: 'next' });

    type('#publish-description', 'Ruido en el ascensor');
    fixture.detectChanges();
    expect(oldPage.cancelled).toBe(true);
    expect(root.textContent).not.toContain(MATCH.title);
    expect(root.textContent).not.toContain('Usar sugerencia');
    vi.advanceTimersByTime(350);
    const newMatches = expectOperation(http, 'SimilarComplaints');
    expect(variablesOf(newMatches)).toEqual({ text: 'Filtración\nRuido en el ascensor' });
    replyData(newMatches, similarData([]));
    replyData(expectOperation(http, 'SuggestedCategory'), { suggestedCategory: NOISE });
    fixture.detectChanges();
    expect(element<HTMLSelectElement>('#publish-category').value).toBe('');
    expect(root.textContent).toContain('No encontramos reclamos parecidos');
    element<HTMLButtonElement>('.suggestion button').click();
    fixture.detectChanges();
    expect(element<HTMLSelectElement>('#publish-category').value).toBe(NOISE.id);
  });

  it('allows publication with matches and does not submit twice', () => {
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] });
    const navigate = vi.spyOn(TestBed.inject(Router), 'navigate').mockResolvedValue(true);
    fillDraft();
    returnMatch();
    expect(root.textContent).toContain(MATCH.title);
    submit();
    const request = expectOperation(http, 'CreateComplaint');
    expect(variablesOf(request)).toEqual({
      title: 'Agua en el pasillo',
      description: 'Se observa una filtración desde ayer.',
      categoryId: NOISE.id,
      anonymous: true,
    });
    submit();
    expect(pending(http, 'CreateComplaint')).toHaveLength(0);
    replyData(request, {
      createComplaint: { complaint: { id: '35' } },
    });
    expect(navigate).toHaveBeenCalledWith(['/residente/reclamos', '35']);
    expect(TestBed.inject(ResidentPublicationToast).visible()).toHaveLength(0);
  });

  it('maps field errors and activates a sanction from structured moderation metadata', () => {
    fillDraft();
    submit();
    expectOperation(http, 'CreateComplaint').flush({
      data: null,
      errors: [
        {
          message: 'Not used for rendering',
          extensions: {
            code: 'INAPPROPRIATE_LANGUAGE',
            details: { title: ['inappropriate_language'] },
            sanction: { endsAt: '2026-12-02T21:00:00-03:00' },
          },
        },
      ],
    });
    fixture.detectChanges();
    expect(element('#publish-title-errors').textContent).toContain('Revisa el lenguaje');
    expect(element('#publish-title').getAttribute('aria-invalid')).toBe('true');
    expect(element('#publish-description').getAttribute('aria-invalid')).toBeNull();
    expect(root.textContent).toContain('hora de Santiago');
    expect(element<HTMLButtonElement>('button[type="submit"]').disabled).toBe(true);
    expect(TestBed.inject(ResidentPublicationToast).visible()).toHaveLength(0);
    expect(element<HTMLTextAreaElement>('#publish-description').value).toContain('filtración');
    type('#publish-title', 'Problema con el agua');
    fixture.detectChanges();
    expect(element('#publish-title').getAttribute('aria-invalid')).toBeNull();
    expect(element<HTMLButtonElement>('button[type="submit"]').disabled).toBe(true);
  });

  it('uses the daily limit and reset time from the server', () => {
    fillDraft();
    submit();
    expectOperation(http, 'CreateComplaint').flush({
      data: null,
      errors: [
        {
          message: 'Not used for rendering',
          extensions: {
            code: 'DAILY_LIMIT_REACHED',
            details: { limit: 5, resetsAt: '2026-11-26T00:00:00-03:00' },
          },
        },
      ],
    });
    fixture.detectChanges();
    expect(element('#publish-error').textContent).toContain('límite diario de 5 reclamos');
    expect(element('#publish-error').textContent).toContain('hora de Santiago');
    expect(element<HTMLInputElement>('input[type="checkbox"]').checked).toBe(true);
  });

  it('requires non-blank text and shows a structured category error without clearing the draft', () => {
    type('#publish-title', '   ');
    submit();
    expect(element('#publish-title-errors').textContent).toContain('Escribe un título');
    expect(document.activeElement).toBe(element('#publish-title'));
    expect(pending(http, 'CreateComplaint')).toHaveLength(0);

    fillDraft();
    submit();
    expectOperation(http, 'CreateComplaint').flush({
      data: null,
      errors: [
        {
          message: 'Not used for rendering',
          extensions: {
            code: 'VALIDATION_ERROR',
            details: { categoryId: ['not_found'] },
          },
        },
      ],
    });
    fixture.detectChanges();
    expect(element('#publish-category-errors').textContent).toContain(
      'La categoría ya no está disponible',
    );
    expect(element<HTMLSelectElement>('#publish-category').value).toBe(NOISE.id);
    expect(element<HTMLTextAreaElement>('#publish-description').value).toContain('filtración');
    submit();
    expect(pending(http, 'CreateComplaint')).toHaveLength(0);
  });

  it('does not allow retrying an unconfirmed publication from the same draft', () => {
    fillDraft();
    submit();
    replyNetworkFailure(expectOperation(http, 'CreateComplaint'));
    fixture.detectChanges();
    expect(element('#publish-error').textContent).toContain('No pudimos confirmar');
    expect(element('#publish-error a').getAttribute('href')).toBe('/residente/reclamos');
    expect(element<HTMLInputElement>('#publish-title').value).toContain('Agua en el pasillo');
    expect(TestBed.inject(ResidentPublicationToast).visible()).toHaveLength(0);
    submit();
    expect(pending(http, 'CreateComplaint')).toHaveLength(0);
  });

  it('does not announce or navigate for a malformed create response', () => {
    const navigate = vi.spyOn(TestBed.inject(Router), 'navigate');
    fillDraft();
    submit();
    replyData(expectOperation(http, 'CreateComplaint'), { createComplaint: { complaint: { id: '' } } });
    fixture.detectChanges();
    expect(navigate).not.toHaveBeenCalled();
    expect(TestBed.inject(ResidentPublicationToast).visible()).toHaveLength(0);
    expect(element('#publish-error').textContent).toContain('No pudimos confirmar');
    expect(element<HTMLSelectElement>('#publish-category').value).toBe(NOISE.id);
  });

  it('ignores a successful create response from an old session', () => {
    const navigate = vi.spyOn(TestBed.inject(Router), 'navigate');
    fillDraft();
    submit();
    const request = expectOperation(http, 'CreateComplaint');
    TestBed.inject(SessionIdentity).establish('new-resident-test');
    replyData(request, { createComplaint: { complaint: { id: '35' } } });
    fixture.detectChanges();
    expect(navigate).not.toHaveBeenCalled();
    expect(TestBed.inject(ResidentPublicationToast).visible()).toHaveLength(0);
    expect(root.querySelector('#publish-error')).toBeNull();
    TestBed.inject(SessionIdentity).clear();
  });
});
