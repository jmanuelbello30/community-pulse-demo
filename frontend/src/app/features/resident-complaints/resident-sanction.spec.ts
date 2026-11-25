import { signal } from '@angular/core';
import { TestBed } from '@angular/core/testing';
import { Subject } from 'rxjs';
import { AuthApi, SessionUser } from '../../core/auth/auth-api';
import { SessionIdentity } from '../../core/auth/session-identity';
import { SessionService } from '../../core/auth/session.service';
import { GraphqlOperationError } from '../../core/graphql/errors';
import { ResidentSanction } from './resident-sanction';

const RESIDENT: SessionUser = {
  id: '1',
  name: 'Rita Residente',
  role: 'resident',
  communityName: 'Torres del Sol',
  activeSanction: null,
};

describe('resident sanction', () => {
  const now = '2026-11-25T10:00:00Z';
  const endsAt = '2026-11-25T10:00:01Z';
  const activeSanction = { startsAt: now, endsAt };
  const user = signal<SessionUser | null>(null);
  const me = vi.fn<() => Subject<SessionUser>>();

  beforeEach(() => {
    user.set(RESIDENT);
    me.mockReset();
    TestBed.configureTestingModule({
      providers: [
        ResidentSanction,
        { provide: SessionService, useValue: { user } },
        { provide: AuthApi, useValue: { me } },
        { provide: SessionIdentity, useValue: { epoch: 1 } },
      ],
    });
  });

  afterEach(() => vi.useRealTimers());

  it('blocks on the moderation response and does not let an older me response clear the sanction', () => {
    const older = new Subject<SessionUser>();
    const current = new Subject<SessionUser>();
    me.mockReturnValueOnce(older).mockReturnValueOnce(current);
    const sanction = TestBed.inject(ResidentSanction);
    sanction.refresh();
    sanction.observeError(new GraphqlOperationError('INAPPROPRIATE_LANGUAGE', 'Rejected', null, { endsAt }));
    expect(sanction.blocked()).toBe(true);
    older.next(RESIDENT);
    older.complete();
    expect(sanction.blocked()).toBe(true);
    expect(sanction.checking()).toBe(true);
    current.next({ ...RESIDENT, activeSanction });
    current.complete();
    expect(sanction.restriction()?.endsAt).toBe(endsAt);
    expect(sanction.checking()).toBe(false);
  });

  it('rechecks at the indicated end and only unblocks after the server confirms', () => {
    vi.useFakeTimers({ toFake: ['Date', 'setTimeout', 'clearTimeout'] });
    vi.setSystemTime(new Date(now));
    user.set({ ...RESIDENT, activeSanction });
    const response = new Subject<SessionUser>();
    me.mockReturnValue(response);
    const sanction = TestBed.inject(ResidentSanction);
    TestBed.tick();
    vi.advanceTimersByTime(1000);
    expect(me).toHaveBeenCalledTimes(1);
    expect(sanction.blocked()).toBe(true);
    response.next(RESIDENT);
    response.complete();
    expect(sanction.blocked()).toBe(false);
  });
});
