import { DestroyRef, Injectable, computed, effect, inject, signal } from '@angular/core';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { AuthApi } from '../../core/auth/auth-api';
import { SessionIdentity } from '../../core/auth/session-identity';
import { SessionService } from '../../core/auth/session.service';
import { GraphqlOperationError } from '../../core/graphql/errors';

interface Restriction {
  readonly endsAt: string | null;
}

/** Scoped to the resident shell; only the server can confirm that a block ended. */
@Injectable()
export class ResidentSanction {
  private readonly session = inject(SessionService);
  private readonly identity = inject(SessionIdentity);
  private readonly api = inject(AuthApi);
  private readonly destroyRef = inject(DestroyRef);
  private readonly override = signal<{ epoch: number; restriction: Restriction | null } | null>(null);
  private readonly retryAt = signal(0);
  private sequence = 0;
  readonly checking = signal(false);
  readonly restriction = computed(() => {
    const user = this.session.user();
    if (user?.role !== 'resident') return null;
    const override = this.override();
    return override?.epoch === this.identity.epoch ? override.restriction : user.activeSanction;
  });
  readonly blocked = computed(() => this.restriction() !== null);

  constructor() {
    effect((onCleanup) => {
      const restriction = this.restriction();
      const retry = this.retryAt();
      if (!restriction) return;
      const end = restriction.endsAt ? Date.parse(restriction.endsAt) : 0;
      const delay = Math.max(250, Math.max(end, retry) - Date.now());
      const timer = setTimeout(() => this.refresh(), Math.min(delay, 2_147_483_647));
      onCleanup(() => clearTimeout(timer));
    });
  }

  observeError(error: unknown): void {
    if (!(error instanceof GraphqlOperationError) || this.session.user()?.role !== 'resident') return;
    const endsAt = error.metadata.endsAt;
    if (error.code !== 'USER_SANCTIONED' && !(error.code === 'INAPPROPRIATE_LANGUAGE' && endsAt)) return;
    this.override.set({ epoch: this.identity.epoch, restriction: { endsAt: endsAt ?? this.restriction()?.endsAt ?? null } });
    this.refresh();
  }

  refresh(): void {
    const user = this.session.user();
    if (user?.role !== 'resident') return;
    const epoch = this.identity.epoch;
    const sequence = ++this.sequence;
    const current = () => sequence === this.sequence && epoch === this.identity.epoch;
    const finish = () => {
      if (current()) {
        this.retryAt.set(Date.now() + 30_000);
        this.checking.set(false);
      }
    };
    this.retryAt.set(Date.now() + 30_000);
    this.checking.set(true);
    this.api.me().pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
      next: (fresh) => {
        if (current() && fresh.id === user.id && fresh.role === 'resident') {
          this.override.set({ epoch, restriction: fresh.activeSanction });
        }
      },
      error: finish,
      complete: finish,
    });
  }
}
