import { TestBed } from '@angular/core/testing';
import { Observable, Subject } from 'rxjs';
import { GraphqlOperationError, GraphqlRequestError } from '../../core/graphql/errors';
import { DateRange } from '../../core/period/period';
import { SummaryApi } from './summary-api';
import { SummaryStore } from './summary-store';
import { ComplaintStatsResponse } from './summary-model';

function response(total: number, from: string, to: string): ComplaintStatsResponse {
  return {
    period: { from, to, timeZone: 'America/Santiago', days: 1 },
    totalComplaints: total,
    supportsSum: 0,
    byStatus: [],
    byCategory: [],
    weekly: [],
    topComplaints: [],
  };
}

const NOVEMBER: DateRange = { from: { year: 2026, month: 11, day: 1 }, to: { year: 2026, month: 11, day: 18 } };
const OCTOBER: DateRange = { from: { year: 2026, month: 10, day: 1 }, to: { year: 2026, month: 10, day: 31 } };

describe('SummaryStore', () => {
  let subjects: Subject<ComplaintStatsResponse>[];
  let store: SummaryStore;

  beforeEach(() => {
    subjects = [];
    const api: Pick<SummaryApi, 'fetch'> = {
      fetch: (): Observable<ComplaintStatsResponse> => {
        const subject = new Subject<ComplaintStatsResponse>();
        subjects.push(subject);
        return subject;
      },
    };
    TestBed.configureTestingModule({
      providers: [SummaryStore, { provide: SummaryApi, useValue: api }],
    });
    store = TestBed.inject(SummaryStore);
  });

  function subjectAt(index: number): Subject<ComplaintStatsResponse> {
    const subject = subjects[index];
    if (subject === undefined) {
      throw new Error(`No request #${index}`);
    }
    return subject;
  }

  it('starts loading and shows the figures once they arrive', () => {
    store.load(NOVEMBER);
    expect(store.state().kind).toBe('loading');
    subjectAt(0).next(response(40, '2026-11-01', '2026-11-18'));
    const state = store.state();
    expect(state.kind === 'ready' && state.view.total).toBe(40);
  });

  it('never replaces the current period with a slow answer for an older one', () => {
    store.load(OCTOBER);
    store.load(NOVEMBER);

    subjectAt(1).next(response(40, '2026-11-01', '2026-11-18'));
    // The October request was cancelled: emitting on it changes nothing.
    subjectAt(0).next(response(5, '2026-10-01', '2026-10-31'));

    const state = store.state();
    expect(state.kind === 'ready' && state.view.total).toBe(40);
    expect(subjectAt(0).observed).toBe(false);
  });

  it('drops the previous figures while a new period loads', () => {
    store.load(NOVEMBER);
    subjectAt(0).next(response(40, '2026-11-01', '2026-11-18'));
    store.load(OCTOBER);
    expect(store.state().kind).toBe('loading');
  });

  it('classifies failures for the screen', () => {
    store.load(NOVEMBER);
    subjectAt(0).error(new GraphqlRequestError('network', 'offline'));
    expect(store.state()).toEqual({ kind: 'error', failure: 'connection' });

    store.load(NOVEMBER);
    subjectAt(1).error(new GraphqlOperationError('INVALID_PERIOD', 'x'));
    expect(store.state()).toEqual({ kind: 'error', failure: 'invalid-period' });

    store.load(NOVEMBER);
    subjectAt(2).error(new GraphqlOperationError('FORBIDDEN', 'x'));
    expect(store.state()).toEqual({ kind: 'error', failure: 'forbidden' });
  });

  it('allows retrying after an error', () => {
    store.load(NOVEMBER);
    subjectAt(0).error(new GraphqlRequestError('network', 'offline'));
    store.load(NOVEMBER);
    expect(store.state().kind).toBe('loading');
    subjectAt(1).next(response(3, '2026-11-01', '2026-11-18'));
    expect(store.state().kind).toBe('ready');
  });
});
