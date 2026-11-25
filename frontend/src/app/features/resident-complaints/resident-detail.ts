import { DOCUMENT } from '@angular/common';
import {
  ChangeDetectionStrategy,
  Component,
  ElementRef,
  Injector,
  afterNextRender,
  computed,
  effect,
  inject,
  input,
  output,
  signal,
  untracked,
  viewChild,
} from '@angular/core';
import { toSignal } from '@angular/core/rxjs-interop';
import { ActivatedRoute, RouterLink } from '@angular/router';
import { Observable, Subscription, map, take } from 'rxjs';
import { SessionIdentity } from '../../core/auth/session-identity';
import { SessionService } from '../../core/auth/session.service';
import { GraphqlOperationError } from '../../core/graphql/errors';
import { formatInstantDateTime } from '../../core/period/calendar-date';
import { formatCount } from '../../shared/format';
import { CategoryChipComponent, StatusChipComponent } from '../../shared/ui/chips';
import { IconComponent } from '../../shared/ui/icon';
import { StateMessageComponent } from '../../shared/ui/state-message';
import { ResidentApi, ResidentDetail } from './resident-api';
import { ResidentSanction } from './resident-sanction';

type SupportPhase = 'idle' | 'sending' | 'uncertain' | 'checking' | 'not-yet' | 'denied';
type DetailState =
  | { kind: 'loading' | 'missing' | 'forbidden' | 'error' }
  | { kind: 'ready'; complaint: ResidentDetail; phase: SupportPhase; checkFailed?: boolean };

@Component({
  selector: 'cp-resident-complaint-detail',
  imports: [CategoryChipComponent, StatusChipComponent, IconComponent, StateMessageComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  templateUrl: './resident-detail.html',
  styleUrl: './resident-detail.scss',
})
export class ResidentComplaintDetail {
  readonly id = input.required<string>();
  readonly page = input(false);
  readonly busyChange = output<boolean>();

  private readonly api = inject(ResidentApi);
  private readonly identity = inject(SessionIdentity);
  private readonly session = inject(SessionService);
  private readonly document = inject(DOCUMENT);
  private readonly injector = inject(Injector);
  protected readonly sanction = inject(ResidentSanction);
  protected readonly date = formatInstantDateTime;
  protected readonly count = formatCount;

  private readonly feedback = viewChild<ElementRef<HTMLElement>>('feedback');
  private readonly unavailable = viewChild<ElementRef<HTMLElement>>('unavailable');
  private readonly reload = signal(0);
  private readonly result = signal<DetailState>({ kind: 'loading' });
  private readonly scope = signal<{ current: () => boolean; requests: Subscription } | null>(null);
  protected readonly state = computed<DetailState>(() =>
    this.scope()?.current() ? this.result() : { kind: 'loading' },
  );
  private readonly busy = computed(() => {
    const state = this.state();
    return state.kind === 'ready' && (state.phase === 'sending' || state.phase === 'checking');
  });

  constructor() {
    effect((onCleanup) => {
      const id = this.id();
      const user = this.session.user();
      const epoch = this.identity.epoch;
      const revision = this.reload();
      const requests = new Subscription();
      this.scope.set({
        current: () =>
          !requests.closed &&
          this.id() === id &&
          this.session.user() === user &&
          this.identity.epoch === epoch &&
          this.reload() === revision,
        requests,
      });
      this.result.set({ kind: 'loading' });
      onCleanup(() => requests.unsubscribe());
      if (user?.role === 'resident') {
        untracked(() => this.read(id));
      }
    });
    effect(() => {
      const busy = this.busy();
      untracked(() => this.busyChange.emit(busy));
    });
  }

  protected retry(): void {
    this.reload.update((value) => value + 1);
  }

  protected support(event: Event): void {
    const state = this.state();
    if (
      state.kind !== 'ready' ||
      state.complaint.viewerHasSupported ||
      this.sanction.blocked() ||
      (state.phase !== 'idle' && state.phase !== 'not-yet')
    ) {
      return;
    }
    const id = state.complaint.id;
    const uncertain = { ...state, phase: 'uncertain' } satisfies DetailState;
    this.focusFeedback(event);
    this.result.set({ ...state, phase: 'sending' });
    this.request(
      this.api.support(id),
      (result) => {
        this.focusFeedback(event);
        this.result.set(
          result.id === id && result.viewerHasSupported
            ? { kind: 'ready', phase: 'idle', complaint: { ...state.complaint, ...result } }
            : uncertain,
        );
      },
      (error) => {
        this.sanction.observeError(error);
        const code = error instanceof GraphqlOperationError ? error.code : null;
        this.focusFeedback(event, code === 'NOT_FOUND');
        switch (code) {
          case 'NOT_FOUND':
            this.result.set({ kind: 'missing' });
            break;
          case 'FORBIDDEN':
            this.result.set({ ...state, phase: 'denied' });
            break;
          case 'USER_SANCTIONED':
            this.result.set({ ...state, phase: 'idle' });
            break;
          default:
            this.result.set(uncertain);
        }
      },
    );
  }

  protected check(event: Event): void {
    const state = this.state();
    if (state.kind === 'ready' && state.phase === 'uncertain') {
      this.result.set({ ...state, phase: 'checking', checkFailed: false });
      this.read(state.complaint.id, { state, event });
    }
  }

  private read(
    id: string,
    check?: { state: Extract<DetailState, { kind: 'ready' }>; event: Event },
  ): void {
    const failed = (error: unknown): void => {
      const code = error instanceof GraphqlOperationError ? error.code : null;
      if (code === 'NOT_FOUND' || code === 'FORBIDDEN') {
        if (check) this.focusFeedback(check.event, true);
        this.result.set({ kind: code === 'NOT_FOUND' ? 'missing' : 'forbidden' });
      } else {
        this.result.set(
          check ? { ...check.state, phase: 'uncertain', checkFailed: true } : { kind: 'error' },
        );
      }
    };
    this.request(
      this.api.detail(id),
      (complaint) => {
        if (complaint.id !== id) {
          failed(null);
          return;
        }
        if (check) this.focusFeedback(check.event);
        this.result.set({
          kind: 'ready',
          complaint,
          phase: check && !complaint.viewerHasSupported ? 'not-yet' : 'idle',
        });
      },
      failed,
    );
  }

  private request<T>(
    response: Observable<T>,
    next: (value: T) => void,
    failed: (error: unknown) => void,
  ): void {
    const scope = this.scope();
    if (!scope?.current()) return;
    let received = false;
    scope.requests.add(
      response.pipe(take(1)).subscribe({
        next: (value) => {
          received = true;
          if (scope.current()) next(value);
        },
        error: (error: unknown) => {
          if (scope.current()) failed(error);
        },
        complete: () => {
          if (!received && scope.current()) failed(null);
        },
      }),
    );
  }

  private focusFeedback(event: Event, unavailable = false): void {
    if (!(event.target instanceof Node) || !this.document.activeElement?.contains(event.target))
      return;
    if (!unavailable) {
      this.feedback()?.nativeElement.focus();
      return;
    }
    afterNextRender(
      () => {
        if (this.document.activeElement === this.document.body)
          this.unavailable()?.nativeElement.focus();
      },
      { injector: this.injector },
    );
  }
}

@Component({
  selector: 'cp-resident-detail-page',
  imports: [ResidentComplaintDetail, RouterLink, IconComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <div class="detail-page">
      <nav aria-label="Navegación del reclamo">
        <a routerLink="/residente/reclamos" queryParamsHandling="preserve">
          <cp-icon name="arrow-left" /> Volver a los reclamos
        </a>
      </nav>
      @if (id(); as complaintId) {
        <cp-resident-complaint-detail class="routed-detail" [id]="complaintId" [page]="true" />
      }
    </div>
  `,
  styles: `
    .detail-page {
      max-width: 68rem;
      margin-inline: auto;
      padding: var(--space-lg) var(--layout-gutter) var(--space-xl);
    }
    nav {
      margin-bottom: var(--space-md);
    }
    a {
      display: inline-flex;
      align-items: center;
      gap: var(--space-sm);
      min-height: var(--control-height);
      color: var(--color-primary-strong);
      font-weight: 600;
    }
  `,
})
export class ResidentDetailPage {
  protected readonly id = toSignal(
    inject(ActivatedRoute).paramMap.pipe(map((params) => params.get('id'))),
  );
}
