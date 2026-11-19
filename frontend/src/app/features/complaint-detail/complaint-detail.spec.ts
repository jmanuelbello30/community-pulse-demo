import { provideHttpClient, withInterceptors } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { TestBed } from '@angular/core/testing';
import { authInterceptor } from '../../core/graphql/auth.interceptor';
import { ResponseShapeError } from '../../core/graphql/decode';
import { expectOperation, replyData, replyError, variablesOf } from '../../../testing/graphql-testing';
import { ComplaintApi, ComplaintDetailStore, decodeComplaint } from './complaint-detail';

function complaintData(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    complaint: {
      id: '12',
      title: 'Filtración en el estacionamiento',
      description: 'Cae agua sobre los puestos 14 y 15.',
      status: 'IN_REVIEW',
      anonymous: false,
      supportsCount: 28,
      createdAt: '2026-11-12T15:00:00-03:00',
      category: { id: '1', name: 'Agua', slug: 'agua' },
      author: { name: 'Ana Morales', unit: 'A-101' },
      ...overrides,
    },
  };
}

describe('complaint detail', () => {
  describe('decoding', () => {
    it('keeps the author of a non-anonymous complaint', () => {
      const detail = decodeComplaint(complaintData(), 'data');
      expect(detail.author).toEqual({ name: 'Ana Morales', unit: 'A-101' });
      expect(detail.supportsCount).toBe(28);
    });

    it('has no author for an anonymous complaint', () => {
      const detail = decodeComplaint(complaintData({ anonymous: true, author: null }), 'data');
      expect(detail.anonymous).toBe(true);
      expect(detail.author).toBeNull();
    });

    it('never exposes an author for an anonymous complaint even if one arrived', () => {
      const detail = decodeComplaint(complaintData({ anonymous: true }), 'data');
      expect(detail.author).toBeNull();
    });

    it('rejects an unknown status', () => {
      expect(() => decodeComplaint(complaintData({ status: 'ARCHIVED' }), 'data')).toThrow(ResponseShapeError);
    });
  });

  describe('store', () => {
    let http: HttpTestingController;
    let store: ComplaintDetailStore;

    beforeEach(() => {
      sessionStorage.clear();
      TestBed.configureTestingModule({
        providers: [
          provideHttpClient(withInterceptors([authInterceptor])),
          provideHttpClientTesting(),
          ComplaintApi,
          ComplaintDetailStore,
        ],
      });
      http = TestBed.inject(HttpTestingController);
      store = TestBed.inject(ComplaintDetailStore);
    });

    afterEach(() => http.verify());

    it('loads the complaint by id', () => {
      store.load('12');
      const request = expectOperation(http, 'Complaint');
      expect(variablesOf(request)).toEqual({ id: '12' });
      replyData(request, complaintData());
      const state = store.state();
      expect(state.kind === 'ready' && state.complaint.title).toBe('Filtración en el estacionamiento');
    });

    it('reports NOT_FOUND as its own state', () => {
      store.load('999');
      replyError(expectOperation(http, 'Complaint'), 'NOT_FOUND');
      expect(store.state()).toEqual({ kind: 'error', failure: 'not-found' });
    });

    it('reports a connection problem and lets the user retry', () => {
      store.load('12');
      expectOperation(http, 'Complaint').error(new ProgressEvent('error'), { status: 0, statusText: 'Unknown' });
      expect(store.state()).toEqual({ kind: 'error', failure: 'connection' });
      store.load('12');
      replyData(expectOperation(http, 'Complaint'), complaintData());
      expect(store.state().kind).toBe('ready');
    });
  });
});
