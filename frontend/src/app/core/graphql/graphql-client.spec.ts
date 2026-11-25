import { provideHttpClient, withInterceptors } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { TestBed } from '@angular/core/testing';
import { SessionIdentity } from '../auth/session-identity';
import { expectOperation, replyData, replyError, replyNetworkFailure } from '../../../testing/graphql-testing';
import { authInterceptor } from './auth.interceptor';
import { readInt, readObject, prop } from './decode';
import { GraphqlOperationError, GraphqlRequestError } from './errors';
import { GraphqlClient, GraphqlOperation } from './graphql-client';

const OPERATION: GraphqlOperation = { name: 'Probe', query: 'query Probe { probe }' };
const decodeProbe = (data: unknown, path: string): number => prop(readObject(data, path), 'probe', path, readInt);

describe('GraphqlClient', () => {
  let client: GraphqlClient;
  let http: HttpTestingController;
  let identity: SessionIdentity;

  beforeEach(() => {
    sessionStorage.clear();
    TestBed.configureTestingModule({
      providers: [provideHttpClient(withInterceptors([authInterceptor])), provideHttpClientTesting()],
    });
    client = TestBed.inject(GraphqlClient);
    http = TestBed.inject(HttpTestingController);
    identity = TestBed.inject(SessionIdentity);
  });

  afterEach(() => http.verify());

  function run(options?: Parameters<GraphqlClient['execute']>[3]): { values: number[]; errors: unknown[]; completed: () => boolean } {
    const values: number[] = [];
    const errors: unknown[] = [];
    let done = false;
    client.execute(OPERATION, {}, decodeProbe, options).subscribe({
      next: (value) => values.push(value),
      error: (error: unknown) => errors.push(error),
      complete: () => (done = true),
    });
    return { values, errors, completed: () => done };
  }

  it('returns decoded data and sends the bearer token to our endpoint only', () => {
    identity.establish('token-a');
    const result = run();
    const request = expectOperation(http, 'Probe');
    expect(request.request.headers.get('Authorization')).toBe('Bearer token-a');
    replyData(request, { probe: 7 });
    expect(result.values).toEqual([7]);
  });

  it('does not send Authorization on public requests', () => {
    identity.establish('token-a');
    run({ auth: 'public' });
    const request = expectOperation(http, 'Probe');
    expect(request.request.headers.has('Authorization')).toBe(false);
    replyData(request, { probe: 1 });
  });

  it('surfaces GraphQL errors even when HTTP answers 200', () => {
    const result = run();
    replyError(expectOperation(http, 'Probe'), 'NOT_FOUND');
    expect(result.values).toEqual([]);
    expect(result.errors[0]).toBeInstanceOf(GraphqlOperationError);
    expect(result.errors[0]).toMatchObject({ code: 'NOT_FOUND' });
  });

  it('decodes a daily limit and its reset timestamp as metadata', () => {
    const result = run();
    const resetsAt = '2026-11-26T00:00:00-03:00';
    expectOperation(http, 'Probe').flush({
      data: null,
      errors: [{ extensions: { code: 'DAILY_LIMIT_REACHED', details: { limit: 3, resetsAt } } }],
    });
    expect(result.errors[0]).toBeInstanceOf(GraphqlOperationError);
    expect(result.errors[0]).toMatchObject({ code: 'DAILY_LIMIT_REACHED', metadata: { limit: 3, resetsAt } });
  });

  it('reads the active sanction end from details, not from sanction', () => {
    const result = run();
    const endsAt = '2026-12-02T14:30:00-03:00';
    expectOperation(http, 'Probe').flush({
      errors: [{ extensions: { code: 'USER_SANCTIONED', details: { endsAt }, sanction: { endsAt: '2026-12-03T14:30:00Z' } } }],
    });
    expect(result.errors[0]).toMatchObject({ code: 'USER_SANCTIONED', metadata: { endsAt } });
  });

  it('preserves moderation field errors and normalizes a newly issued sanction end', () => {
    const result = run();
    const details = { title: ['inappropriate_language'], description: ['inappropriate_language'] };
    const endsAt = '2026-12-02T14:30:00-03:00';
    expectOperation(http, 'Probe').flush({
      errors: [{ extensions: { code: 'INAPPROPRIATE_LANGUAGE', details, sanction: { endsAt } } }],
    });
    expect(result.errors[0]).toMatchObject({ code: 'INAPPROPRIATE_LANGUAGE', details, metadata: { endsAt } });
  });

  it.each([
    { code: 'DAILY_LIMIT_REACHED', details: { limit: 2.5, resetsAt: '2026-11-26' } },
    { code: 'USER_SANCTIONED', details: { endsAt: true } },
    { code: 'INAPPROPRIATE_LANGUAGE', details: { title: ['inappropriate_language'] } },
    { code: 'INAPPROPRIATE_LANGUAGE', sanction: { endsAt: '2026-99-99T14:30:00Z' } },
    { code: 'VALIDATION_ERROR', sanction: { endsAt: '2026-12-02T14:30:00Z' } },
  ])('omits absent, invalid or unrelated metadata for $code without masking the error', (extensions) => {
    const result = run();
    expectOperation(http, 'Probe').flush({ errors: [{ extensions }] });
    expect(result.errors[0]).toBeInstanceOf(GraphqlOperationError);
    expect(result.errors[0]).toMatchObject({ code: extensions.code });
    expect(result.errors[0]).toHaveProperty('metadata', {});
  });

  it('maps unknown error codes to UNKNOWN', () => {
    const result = run();
    replyError(expectOperation(http, 'Probe'), 'SOMETHING_NEW');
    expect(result.errors[0]).toMatchObject({ code: 'UNKNOWN' });
  });

  it('treats data null without errors as an invalid response', () => {
    const result = run();
    expectOperation(http, 'Probe').flush({ data: null });
    expect(result.errors[0]).toMatchObject({ kind: 'invalid-response' });
  });

  it('rejects data whose shape does not match what the screen needs', () => {
    const result = run();
    replyData(expectOperation(http, 'Probe'), { probe: 'siete' });
    expect(result.errors[0]).toBeInstanceOf(GraphqlRequestError);
    expect(result.errors[0]).toMatchObject({ kind: 'invalid-response' });
  });

  it('distinguishes a connection failure from an API error', () => {
    const result = run();
    replyNetworkFailure(expectOperation(http, 'Probe'));
    expect(result.errors[0]).toMatchObject({ kind: 'network' });
  });

  it('reports a server failure', () => {
    const result = run();
    expectOperation(http, 'Probe').flush('boom', { status: 502, statusText: 'Bad Gateway' });
    expect(result.errors[0]).toMatchObject({ kind: 'server' });
  });

  it('reads the GraphQL error Rails returns with HTTP 400 for bad variables', () => {
    const result = run();
    replyError(expectOperation(http, 'Probe'), 'INVALID_VARIABLES', 400);
    expect(result.errors[0]).toMatchObject({ code: 'INVALID_VARIABLES' });
  });

  describe('responses that belong to an older session', () => {
    it('ends the session that was rejected', () => {
      identity.establish('token-a');
      const result = run();
      replyError(expectOperation(http, 'Probe'), 'UNAUTHENTICATED');
      expect(identity.snapshot().token).toBeNull();
      // The rejection ended the session, so the answer is dropped silently.
      expect(result.errors).toEqual([]);
      expect(result.completed()).toBe(true);
    });

    it('does not let a late UNAUTHENTICATED of session A close session B', () => {
      identity.establish('token-a');
      const lateA = run();
      const requestA = expectOperation(http, 'Probe');

      identity.clear();
      identity.establish('token-b');

      replyError(requestA, 'UNAUTHENTICATED');
      expect(identity.snapshot().token).toBe('token-b');
      expect(lateA.errors).toEqual([]);
      expect(lateA.values).toEqual([]);
    });

    it('drops a late successful answer after the session changed', () => {
      identity.establish('token-a');
      const lateA = run();
      const requestA = expectOperation(http, 'Probe');
      identity.clear();
      replyData(requestA, { probe: 99 });
      expect(lateA.values).toEqual([]);
      expect(lateA.completed()).toBe(true);
    });

    it('drops a late connection error after the session changed', () => {
      identity.establish('token-a');
      const lateA = run();
      const requestA = expectOperation(http, 'Probe');
      identity.clear();
      replyNetworkFailure(requestA);
      expect(lateA.errors).toEqual([]);
    });
  });
});
