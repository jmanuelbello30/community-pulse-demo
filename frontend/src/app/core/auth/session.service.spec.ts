import { provideHttpClient, withInterceptors } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { TestBed } from '@angular/core/testing';
import {
  expectOperation,
  pending,
  replyData,
  replyError,
  replyNetworkFailure,
  signInData,
  userData,
} from '../../../testing/graphql-testing';
import { authInterceptor } from '../graphql/auth.interceptor';
import { SessionIdentity } from './session-identity';
import { SessionService } from './session.service';

const TOKEN_KEY = 'community-pulse.session-token';

describe('SessionService', () => {
  let http: HttpTestingController;

  function createService(storedToken: string | null = null): SessionService {
    sessionStorage.clear();
    if (storedToken !== null) {
      sessionStorage.setItem(TOKEN_KEY, storedToken);
    }
    TestBed.configureTestingModule({
      providers: [provideHttpClient(withInterceptors([authInterceptor])), provideHttpClientTesting()],
    });
    http = TestBed.inject(HttpTestingController);
    return TestBed.inject(SessionService);
  }

  afterEach(() => http.verify());

  describe('restoring the session', () => {
    it('is anonymous without a stored token and makes no request', async () => {
      const session = createService();
      await session.ensureRestored();
      expect(session.state()).toEqual({ status: 'anonymous', notice: null });
    });

    it('restores a valid session through `me` and exposes the role', async () => {
      const session = createService('stored');
      const restored = session.ensureRestored();
      expect(session.state().status).toBe('unknown');
      const request = expectOperation(http, 'Me');
      expect(request.request.headers.get('Authorization')).toBe('Bearer stored');
      replyData(request, { me: userData('admin') });
      await restored;
      expect(session.user()).toMatchObject({ role: 'admin', communityName: 'Torres del Sol' });
    });

    it('treats UNAUTHENTICATED as an expired session and clears the token', async () => {
      const session = createService('stored');
      const restored = session.ensureRestored();
      replyError(expectOperation(http, 'Me'), 'UNAUTHENTICATED');
      await restored;
      expect(session.state()).toEqual({ status: 'anonymous', notice: 'expired' });
      expect(sessionStorage.getItem(TOKEN_KEY)).toBeNull();
    });

    it('keeps the token when the network fails and recovers on retry', async () => {
      const session = createService('stored');
      const restored = session.ensureRestored();
      replyNetworkFailure(expectOperation(http, 'Me'));
      await restored;
      expect(session.state().status).toBe('unavailable');
      expect(sessionStorage.getItem(TOKEN_KEY)).toBe('stored');

      const retried = session.retryRestore();
      replyData(expectOperation(http, 'Me'), { me: userData('resident') });
      await retried;
      expect(session.user()?.role).toBe('resident');
    });

    it('keeps the token on a server error (not a rejected session)', async () => {
      const session = createService('stored');
      const restored = session.ensureRestored();
      expectOperation(http, 'Me').flush('boom', { status: 500, statusText: 'Server Error' });
      await restored;
      expect(session.state().status).toBe('unavailable');
      expect(sessionStorage.getItem(TOKEN_KEY)).toBe('stored');
    });

    it('ignores a restore answer that arrives after a logout', async () => {
      const session = createService('stored');
      const restored = session.ensureRestored();
      const restoreRequest = expectOperation(http, 'Me');

      session.logout();
      replyData(expectOperation(http, 'SignOut'), { signOut: { success: true } });
      replyData(restoreRequest, { me: userData('admin') });
      await restored;

      expect(session.state()).toEqual({ status: 'anonymous', notice: null });
    });
  });

  describe('signing in', () => {
    it('establishes the session from the response and never stores the password', async () => {
      const session = createService();
      await session.ensureRestored();
      const outcome = session.signIn('a@demo.example', 'secret-password');
      const request = expectOperation(http, 'SignIn');
      expect(request.request.headers.has('Authorization')).toBe(false);
      replyData(request, signInData('token-a'));
      expect(await outcome).toBe('ok');
      expect(session.user()?.name).toBe('Marcos Vidal');
      expect(sessionStorage.getItem(TOKEN_KEY)).toBe('token-a');
      expect(JSON.stringify(sessionStorage)).not.toContain('secret-password');
    });

    it('reports invalid credentials without touching the session', async () => {
      const session = createService();
      await session.ensureRestored();
      const outcome = session.signIn('a@demo.example', 'wrong');
      replyError(expectOperation(http, 'SignIn'), 'INVALID_CREDENTIALS');
      expect(await outcome).toBe('invalid-credentials');
      expect(session.state().status).toBe('anonymous');
    });

    it('reports a connection problem separately', async () => {
      const session = createService();
      await session.ensureRestored();
      const outcome = session.signIn('a@demo.example', 'secret');
      replyNetworkFailure(expectOperation(http, 'SignIn'));
      expect(await outcome).toBe('connection');
    });

    it('discards an old login answer that arrives after a newer one and revokes its token', async () => {
      const session = createService();
      await session.ensureRestored();
      const first = session.signIn('a@demo.example', 'one');
      const second = session.signIn('b@demo.example', 'two');
      const [firstRequest, secondRequest] = pending(http, 'SignIn');
      if (firstRequest === undefined || secondRequest === undefined) {
        throw new Error('Expected two pending sign-in requests');
      }

      replyData(secondRequest, signInData('token-b'));
      expect(await second).toBe('ok');

      replyData(firstRequest, signInData('token-a'));
      expect(await first).toBe('stale');
      expect(sessionStorage.getItem(TOKEN_KEY)).toBe('token-b');

      const revoke = expectOperation(http, 'SignOut');
      expect(revoke.request.headers.get('Authorization')).toBe('Bearer token-a');
      replyData(revoke, { signOut: { success: true } });
    });

    it('does not install a login that finishes after a logout', async () => {
      const session = createService();
      await session.ensureRestored();
      const outcome = session.signIn('a@demo.example', 'one');
      const request = expectOperation(http, 'SignIn');
      session.logout();
      replyData(request, signInData('token-late'));
      expect(await outcome).toBe('stale');
      expect(session.state().status).toBe('anonymous');
      replyData(expectOperation(http, 'SignOut'), { signOut: { success: true } });
    });
  });

  describe('logging out', () => {
    async function signedIn(token: string): Promise<SessionService> {
      const session = createService();
      await session.ensureRestored();
      const outcome = session.signIn('a@demo.example', 'pw');
      replyData(expectOperation(http, 'SignIn'), signInData(token));
      await outcome;
      return session;
    }

    it('clears local data immediately and revokes with the token of that session', async () => {
      const session = await signedIn('token-a');
      session.logout();
      expect(session.state()).toEqual({ status: 'anonymous', notice: null });
      expect(sessionStorage.getItem(TOKEN_KEY)).toBeNull();
      const revoke = expectOperation(http, 'SignOut');
      expect(revoke.request.headers.get('Authorization')).toBe('Bearer token-a');
      replyData(revoke, { signOut: { success: true } });
      expect(session.state()).toEqual({ status: 'anonymous', notice: null });
    });

    it('warns honestly when the revocation could not be confirmed', async () => {
      const session = await signedIn('token-a');
      session.logout();
      replyNetworkFailure(expectOperation(http, 'SignOut'));
      expect(session.state()).toEqual({ status: 'anonymous', notice: 'sign-out-unconfirmed' });
    });

    it('does not warn when the token was already invalid', async () => {
      const session = await signedIn('token-a');
      session.logout();
      replyError(expectOperation(http, 'SignOut'), 'UNAUTHENTICATED');
      expect(session.state()).toEqual({ status: 'anonymous', notice: null });
    });

    it('lets a late logout failure never touch a later login', async () => {
      const session = await signedIn('token-a');
      session.logout();
      const revokeA = expectOperation(http, 'SignOut');

      const loggingIn = session.signIn('b@demo.example', 'pw');
      replyData(expectOperation(http, 'SignIn'), signInData('token-b'));
      await loggingIn;

      replyNetworkFailure(revokeA);
      expect(session.state().status).toBe('authenticated');
      expect(sessionStorage.getItem(TOKEN_KEY)).toBe('token-b');
    });
  });

  describe('late rejections', () => {
    it('does not let session A\'s late UNAUTHENTICATED close session B', async () => {
      const session = createService('token-a');
      const restored = session.ensureRestored();
      replyData(expectOperation(http, 'Me'), { me: userData('admin') });
      await restored;

      // A request sent with session A is still in flight...
      const identity = TestBed.inject(SessionIdentity);
      const staleEpoch = identity.epoch;

      // ...the user logs out and signs in as B...
      session.logout();
      replyData(expectOperation(http, 'SignOut'), { signOut: { success: true } });
      const loggingIn = session.signIn('b@demo.example', 'pw');
      replyData(expectOperation(http, 'SignIn'), signInData('token-b'));
      await loggingIn;

      // ...and then the rejection for A arrives.
      expect(identity.expire(staleEpoch)).toBe(false);
      expect(session.state().status).toBe('authenticated');
      expect(sessionStorage.getItem(TOKEN_KEY)).toBe('token-b');
    });
  });
});
