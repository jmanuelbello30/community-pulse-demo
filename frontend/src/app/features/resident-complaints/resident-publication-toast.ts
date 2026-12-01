import { DestroyRef, Injectable, computed, inject, signal } from '@angular/core';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { NavigationEnd, Router } from '@angular/router';
import { Subscription, timer } from 'rxjs';
import { SessionIdentity } from '../../core/auth/session-identity';

@Injectable()
export class ResidentPublicationToast {
  private readonly identity = inject(SessionIdentity);
  private readonly destroyRef = inject(DestroyRef);
  private readonly router = inject(Router);
  private readonly notice = signal<{ epoch: number } | null>(null);
  private pending?: { epoch: number; destination: string };
  private destination?: string;
  private expiry?: Subscription;

  readonly visible = computed(() => {
    const notice = this.notice();
    return notice?.epoch === this.identity.epoch ? [notice] : [];
  });

  constructor() {
    this.router.events.pipe(takeUntilDestroyed()).subscribe((event) => {
      if (!(event instanceof NavigationEnd)) return;
      const destination = event.urlAfterRedirects;
      if (destination !== this.destination) this.clear();
      const pending = this.pending;
      this.pending = undefined;
      if (pending?.destination !== destination || pending.epoch !== this.identity.epoch) return;
      this.destination = destination;
      this.notice.set({ epoch: pending.epoch });
      this.expiry = timer(6000).pipe(takeUntilDestroyed(this.destroyRef)).subscribe(() => this.clear());
    });
  }

  expectArrival(epoch: number, destination: string): void {
    if (epoch !== this.identity.epoch) return;
    this.clear();
    this.pending = { epoch, destination };
  }

  private clear(): void {
    this.expiry?.unsubscribe();
    this.destination = undefined;
    this.notice.set(null);
  }
}
