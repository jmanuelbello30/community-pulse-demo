import { provideHttpClient, withInterceptors } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { TestBed } from '@angular/core/testing';
import { SessionIdentity } from '../../core/auth/session-identity';
import { authInterceptor } from '../../core/graphql/auth.interceptor';
import { DateRange } from '../../core/period/period';
import { assemblyData } from '../../../testing/assembly-fixtures';
import { expectOperation, replyData, replyError, replyNetworkFailure, variablesOf } from '../../../testing/graphql-testing';
import { AssemblyApi } from './assembly-api';
import { AssemblyState, AssemblyStore } from './assembly-store';

const TOKEN_KEY = 'community-pulse.session-token';
const NOVEMBER: DateRange = { from: { year: 2026, month: 11, day: 1 }, to: { year: 2026, month: 11, day: 18 } };
const OCTOBER: DateRange = { from: { year: 2026, month: 10, day: 1 }, to: { year: 2026, month: 10, day: 31 } };

describe('AssemblyStore', () => {
  let http: HttpTestingController;
  let store: AssemblyStore;

  beforeEach(() => {
    sessionStorage.clear();
    sessionStorage.setItem(TOKEN_KEY, 'token-a');
    TestBed.configureTestingModule({
      providers: [provideHttpClient(withInterceptors([authInterceptor])), provideHttpClientTesting(), AssemblyApi, AssemblyStore],
    });
    http = TestBed.inject(HttpTestingController);
    store = TestBed.inject(AssemblyStore);
  });

  afterEach(() => http.verify());

  function ready(): Extract<AssemblyState, { kind: 'ready' }> {
    const state = store.state();
    if (state.kind !== 'ready') {
      throw new Error(`Expected ready, got ${state.kind}`);
    }
    return state;
  }

  it('asks for the period and a ranking of ten with one single operation', () => {
    store.load(NOVEMBER);
    expect(store.state().kind).toBe('loading');
    const request = expectOperation(http, 'AssemblyReport');
    expect(variablesOf(request)).toEqual({ from: '2026-11-01', to: '2026-11-18', topLimit: 10 });
    replyData(request, assemblyData());
    expect(ready().view.total).toBe(40);
    expect(ready().view.communityName).toBe('Torres del Sol');
  });

  it('keeps the generation instant of the response it shows and updates it on reload', () => {
    store.load(NOVEMBER);
    replyData(expectOperation(http, 'AssemblyReport'), assemblyData({ generatedAt: '2026-11-18T18:45:00-03:00' }));
    expect(ready().view.generatedAtLabel).toBe('18 de noviembre de 2026, 18:45 h');
    expect(ready().view.generatedAtLabel).toBe('18 de noviembre de 2026, 18:45 h');
    store.load(NOVEMBER);
    replyData(expectOperation(http, 'AssemblyReport'), assemblyData({ generatedAt: '2026-11-18T19:10:00-03:00' }));
    expect(ready().view.generatedAtLabel).toBe('18 de noviembre de 2026, 19:10 h');
  });

  it('drops the previous report while the next period loads', () => {
    store.load(NOVEMBER);
    replyData(expectOperation(http, 'AssemblyReport'), assemblyData());
    store.load(OCTOBER);
    expect(store.state()).toEqual({ kind: 'loading' });
    replyData(expectOperation(http, 'AssemblyReport'), assemblyData({ totalComplaints: 3 }));
    expect(ready().view.total).toBe(3);
  });

  it('ignores the answer of an older period', () => {
    store.load(NOVEMBER);
    const older = expectOperation(http, 'AssemblyReport');
    store.load(OCTOBER);
    const newer = expectOperation(http, 'AssemblyReport');
    replyData(newer, assemblyData({ totalComplaints: 3, period: { from: '2026-10-01', to: '2026-10-31', timeZone: 'America/Santiago', days: 31 } }));
    expect(older.cancelled).toBe(true);
    expect(ready().view.periodLabel).toBe('1 oct 2026 – 31 oct 2026');
  });

  it('shows no report for a failed period and can retry', () => {
    store.load(NOVEMBER);
    replyNetworkFailure(expectOperation(http, 'AssemblyReport'));
    expect(store.state()).toEqual({ kind: 'error', failure: 'connection' });
    store.load(NOVEMBER);
    replyData(expectOperation(http, 'AssemblyReport'), assemblyData());
    expect(store.state().kind).toBe('ready');
  });

  it.each([
    ['INVALID_PERIOD', 'invalid-period'],
    ['FORBIDDEN', 'forbidden'],
  ])('maps %s to %s', (code, failure) => {
    store.load(NOVEMBER);
    replyError(expectOperation(http, 'AssemblyReport'), code);
    expect(store.state()).toEqual({ kind: 'error', failure });
  });

  it('rejects an answer that does not match the contract', () => {
    store.load(NOVEMBER);
    replyData(expectOperation(http, 'AssemblyReport'), { assemblyReport: { totalComplaints: 'muchos' } });
    expect(store.state()).toEqual({ kind: 'error', failure: 'unexpected' });
  });

  it('ignores an answer that arrives after the session changed', () => {
    store.load(NOVEMBER);
    const inFlight = expectOperation(http, 'AssemblyReport');
    TestBed.inject(SessionIdentity).establish('token-b');
    replyData(inFlight, assemblyData());
    expect(store.state()).toEqual({ kind: 'loading' });
  });

  it('UNAUTHENTICATED ends only the current session and shows no report', () => {
    const identity = TestBed.inject(SessionIdentity);
    let expired = 0;
    identity.expired$.subscribe(() => expired++);
    store.load(NOVEMBER);
    replyError(expectOperation(http, 'AssemblyReport'), 'UNAUTHENTICATED');
    expect(expired).toBe(1);
    expect(store.state()).toEqual({ kind: 'loading' });
  });
});
