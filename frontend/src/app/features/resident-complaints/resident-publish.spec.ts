import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { Component, input, output, signal } from '@angular/core';
import { ComponentFixture, TestBed } from '@angular/core/testing';
import { Router, provideRouter } from '@angular/router';
import {
  expectOperation,
  pending,
  replyData,
  replyNetworkFailure,
  variablesOf,
} from '../../../testing/graphql-testing';
import { GraphqlOperationError } from '../../core/graphql/errors';
import { ResidentComplaintDetail } from './resident-detail';
import { ResidentPublishPage } from './resident-publish';
import { ResidentSanction } from './resident-sanction';

@Component({ selector: 'cp-resident-complaint-detail', template: `<p>Reclamo {{ id() }}</p>` })
class ReviewDetailStub {
  readonly id = input.required<string>();
  readonly busyChange = output<boolean>();
}

const WATER = { id: '1', name: 'Agua', slug: 'agua' };
const NOISE = { id: '2', name: 'Ruidos', slug: 'ruidos' };
const MATCH = {
  id: '24',
  title: 'Filtración en el pasillo',
  description: 'Hay agua cerca de la salida.',
  status: 'IN_REVIEW',
  anonymous: true,
  supportsCount: 4,
  createdAt: '2026-11-20T12:00:00-03:00',
  category: WATER,
  author: null,
};

function similarData(nodes: readonly (typeof MATCH)[], cursor: string | null = null): object {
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
        { provide: ResidentSanction, useValue: { blocked, observeError } },
      ],
    }).overrideComponent(ResidentPublishPage, {
      remove: { imports: [ResidentComplaintDetail] },
      add: { imports: [ReviewDetailStub] },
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

  function returnMatch(): void {
    vi.advanceTimersByTime(350);
    replyData(expectOperation(http, 'SuggestedCategory'), { suggestedCategory: WATER });
    replyData(expectOperation(http, 'SimilarComplaints'), similarData([MATCH]));
    fixture.detectChanges();
  }

  it('keeps the whole draft and restores focus when closing a review', async () => {
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] });
    fillDraft();
    returnMatch();
    const review = element<HTMLButtonElement>('button[aria-label^="Revisar para apoyar"]');
    review.click();
    fixture.detectChanges();
    await fixture.whenStable();

    expect(element('[role="dialog"]').textContent).toContain(`Reclamo ${MATCH.id}`);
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
      createComplaint: { complaint: { id: '35', supportsCount: 1, viewerHasSupported: true } },
    });
    expect(navigate).toHaveBeenCalledWith(['/residente/reclamos', '35']);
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
    submit();
    expect(pending(http, 'CreateComplaint')).toHaveLength(0);
  });
});
