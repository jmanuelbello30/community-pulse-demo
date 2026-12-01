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
import { FormControl, FormGroup, ReactiveFormsModule } from '@angular/forms';
import { ActivatedRoute, RouterLink } from '@angular/router';
import { Observable, Subscription, map, take } from 'rxjs';
import { SessionIdentity } from '../../core/auth/session-identity';
import { SessionService } from '../../core/auth/session.service';
import { GraphqlOperationError } from '../../core/graphql/errors';
import { formatInstantDateTime } from '../../core/period/calendar-date';
import { formatCount } from '../../shared/format';
import {
  CategoryChipComponent,
  ReportedComplaintChipComponent,
  StatusChipComponent,
} from '../../shared/ui/chips';
import { IconComponent } from '../../shared/ui/icon';
import { StateMessageComponent } from '../../shared/ui/state-message';
import {
  ComplaintFlagReason, ResidentApi, ResidentCard, ResidentDetail, ResidentReportResult, ResidentReportSnapshot,
} from './resident-api';
import { ResidentSanction } from './resident-sanction';

type SupportPhase = 'idle' | 'sending' | 'uncertain' | 'checking' | 'checking-pending' | 'not-yet' | 'denied';
type ReportPhase = 'idle' | 'confirming' | 'sending' | 'uncertain' | 'checking' | 'not-yet' | 'denied' | 'confirmed';
type DetailState =
  | { kind: 'loading' | 'missing' | 'forbidden' | 'error' }
  | {
      kind: 'ready';
      complaint: ResidentDetail;
      phase: SupportPhase;
      checkFailed?: boolean;
      supportConfirmed?: boolean;
    };
type DetailCheck = {
  kind: 'support' | 'pending';
  state: Extract<DetailState, { kind: 'ready' }>;
  event: Event;
};

export type ResidentSupportSnapshot = Pick<
  ResidentCard,
  'id' | 'supportsCount' | 'viewerHasSupported' | 'viewerIsAuthor'
>;

@Component({
  selector: 'cp-resident-complaint-detail',
  imports: [
    CategoryChipComponent,
    ReportedComplaintChipComponent,
    StatusChipComponent,
    IconComponent,
    StateMessageComponent,
    ReactiveFormsModule,
  ],
  changeDetection: ChangeDetectionStrategy.OnPush,
  templateUrl: './resident-detail.html',
  styleUrl: './resident-detail.scss',
})
export class ResidentComplaintDetail {
  readonly id = input.required<string>();
  readonly page = input(false);
  readonly busyChange = output<boolean>();
  readonly supportStateChange = output<ResidentSupportSnapshot>();
  readonly reportStateChange = output<ResidentReportSnapshot>();
  readonly resolutionRead = output<string>();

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
  private readonly reportFeedback = viewChild<ElementRef<HTMLElement>>('reportFeedback');
  private readonly reportAction = viewChild<ElementRef<HTMLButtonElement>>('reportAction');
  private readonly closureFeedback = viewChild<ElementRef<HTMLElement>>('closureFeedback');
  protected readonly closureConflict = signal(false);
  private readonly reasonField = viewChild<ElementRef<HTMLSelectElement>>('reasonField');
  protected readonly reportForm = new FormGroup({
    reason: new FormControl<ComplaintFlagReason | ''>('', { nonNullable: true }),
  });
  protected readonly reportPhase = signal<ReportPhase>('idle');
  protected readonly reportCheckFailed = signal(false);
  private readonly reload = signal(0);
  private readonly result = signal<DetailState>({ kind: 'loading' });
  private readonly scope = signal<{ current: () => boolean; requests: Subscription } | null>(null);
  protected readonly state = computed<DetailState>(() =>
    this.scope()?.current() ? this.result() : { kind: 'loading' },
  );
  protected readonly busy = computed(() => {
    const state = this.state();
    const report = this.reportPhase();
    return state.kind === 'ready' &&
      (state.phase === 'sending' || state.phase === 'checking' || state.phase === 'checking-pending' ||
        report === 'sending' || report === 'checking');
  });
  readonly supportUncertain = computed(() => {
    const state = this.state();
    return state.kind === 'ready' && state.phase === 'uncertain';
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
      this.closureConflict.set(false);
      this.reportPhase.set('idle');
      this.reportCheckFailed.set(false);
      untracked(() => this.reportForm.reset());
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
      state.complaint.status === 'RESOLVED' ||
      state.complaint.viewerIsAuthor ||
      state.complaint.viewerHasSupported ||
      state.complaint.viewerHasPendingReport ||
      this.sanction.blocked() ||
      this.busy() ||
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
        if (result.id !== id || !result.viewerHasSupported) {
          this.result.set(uncertain);
          return;
        }
        this.result.set({
          kind: 'ready',
          phase: 'idle',
          complaint: { ...state.complaint, ...result },
          supportConfirmed: true,
        });
        this.supportStateChange.emit({ ...result, viewerIsAuthor: state.complaint.viewerIsAuthor });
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
          case 'COMPLAINT_RESOLVED':
            this.refreshAfterClosure(id);
            break;
          case 'PENDING_OWN_REPORT':
            this.result.set({
              kind: 'ready',
              phase: 'idle',
              complaint: { ...state.complaint, viewerHasReported: true, viewerHasPendingReport: true },
            });
            if (this.reportPhase() === 'uncertain') this.reportPhase.set('confirmed');
            break;
          case 'OWN_COMPLAINT': {
            const complaint = { ...state.complaint, viewerIsAuthor: true };
            this.result.set({ kind: 'ready', complaint, phase: 'idle' });
            this.emitSupportState(complaint);
            break;
          }
          default:
            this.result.set(uncertain);
        }
      },
    );
  }

  protected check(event: Event): void {
    const state = this.state();
    if (state.kind === 'ready' && state.phase === 'uncertain' && !this.busy()) {
      this.result.set({ ...state, phase: 'checking', checkFailed: false });
      this.read(state.complaint.id, { kind: 'support', state, event });
    }
  }

  protected checkPendingReport(event: Event): void {
    const state = this.state();
    if (state.kind !== 'ready' || !state.complaint.viewerHasPendingReport ||
        state.complaint.viewerIsAuthor || state.complaint.viewerHasSupported ||
        state.phase === 'uncertain' || this.busy()) return;
    this.result.set({ ...state, phase: 'checking-pending', checkFailed: false });
    this.read(state.complaint.id, { kind: 'pending', state, event });
  }

  protected openReport(): void {
    const view = this.state();
    const phase = this.reportPhase();
    if (view.kind !== 'ready' || view.complaint.status === 'RESOLVED' || view.complaint.viewerIsAuthor || view.complaint.viewerHasReported ||
        this.busy() || (phase !== 'idle' && phase !== 'not-yet')) return;
    this.reportForm.reset();
    this.reportPhase.set('confirming');
    this.focusReportControl(this.reasonField);
  }

  protected cancelReport(): void {
    if (this.reportPhase() !== 'confirming') return;
    this.reportPhase.set('idle');
    this.focusReportControl(this.reportAction);
  }

  protected sendReport(event: Event): void {
    const view = this.state();
    const reason = this.reportForm.controls.reason.value;
    if (view.kind !== 'ready' || view.complaint.status === 'RESOLVED' || view.complaint.viewerIsAuthor || view.complaint.viewerHasReported ||
        this.busy() || this.reportPhase() !== 'confirming' ||
        (reason !== 'INAPPROPRIATE_LANGUAGE' && reason !== 'MISUSE')) return;
    this.focusReportFeedback(event);
    this.reportPhase.set('sending');
    const id = view.complaint.id;
    this.request(this.api.report(id, reason), (report) => {
      if (report.id !== id || !report.viewerHasReported) {
        this.reportPhase.set('uncertain');
        return;
      }
      this.applyReport(view, report);
    }, (error) => this.reportFailed(view, event, error, false));
  }

  protected checkReport(event: Event): void {
    const view = this.state();
    if (view.kind !== 'ready' || this.reportPhase() !== 'uncertain' || this.busy()) return;
    this.reportCheckFailed.set(false);
    this.reportPhase.set('checking');
    const id = view.complaint.id;
    this.request(this.api.detail(id), (complaint) => {
      if (complaint.id !== id) {
        this.reportFailed(view, event, null, true);
        return;
      }
      this.focusReportFeedback(event);
      this.applyReport({ ...view, complaint }, complaint);
      if (complaint.status === 'RESOLVED') this.resolutionRead.emit(id);
    }, (error) => this.reportFailed(view, event, error, true));
  }

  private applyReport(
    view: Extract<DetailState, { kind: 'ready' }>,
    { id, hasPendingReports, viewerHasReported, viewerHasPendingReport }: ResidentReportResult,
    viewerIsAuthor = view.complaint.viewerIsAuthor,
  ): void {
    const report = { id, hasPendingReports, viewerHasReported };
    this.result.set({
      ...view, complaint: { ...view.complaint, ...report, viewerIsAuthor, viewerHasPendingReport },
    });
    this.reportPhase.set(viewerHasReported ? 'confirmed' : 'not-yet');
    this.reportStateChange.emit(report);
  }

  private reportFailed(
    view: Extract<DetailState, { kind: 'ready' }>, event: Event, error: unknown, checking: boolean,
  ): void {
    const code = error instanceof GraphqlOperationError ? error.code : null;
    if (code === 'NOT_FOUND' || (checking && code === 'FORBIDDEN')) {
      this.focusReportFeedback(event);
      if (this.document.activeElement === this.reportFeedback()?.nativeElement) this.focusUnavailable();
      this.result.set({ kind: code === 'NOT_FOUND' ? 'missing' : 'forbidden' });
    } else if (code === 'COMPLAINT_RESOLVED') {
      this.refreshAfterClosure(view.complaint.id);
    } else if (code === 'OWN_COMPLAINT') {
      const complaint = { ...view.complaint, viewerIsAuthor: true };
      this.result.set({ ...view, complaint });
      this.reportPhase.set('idle');
      this.emitSupportState(complaint);
    } else if (code === 'FORBIDDEN') {
      this.reportPhase.set('denied');
    } else {
      this.reportCheckFailed.set(checking);
      this.reportPhase.set('uncertain');
    }
  }

  private refreshAfterClosure(id: string): void {
    this.focusReportControl(this.closureFeedback);
    this.closureConflict.set(true);
    this.reportPhase.set('idle');
    this.result.set({ kind: 'loading' });
    this.read(id);
  }

  private read(
    id: string,
    check?: DetailCheck,
  ): void {
    const failed = (error: unknown): void => {
      const code = error instanceof GraphqlOperationError ? error.code : null;
      if (code === 'NOT_FOUND' || code === 'FORBIDDEN') {
        if (check) this.focusFeedback(check.event, true);
        this.result.set({ kind: code === 'NOT_FOUND' ? 'missing' : 'forbidden' });
      } else {
        this.result.set(
          check ? { ...check.state, checkFailed: true } : { kind: 'error' },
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
        if (check && (check.kind === 'support' || !complaint.viewerHasPendingReport ||
            complaint.viewerIsAuthor || complaint.viewerHasSupported)) this.focusFeedback(check.event);
        const supportCheck = check?.kind === 'support';
        this.result.set({
          kind: 'ready',
          complaint,
          phase: supportCheck && !complaint.viewerIsAuthor && !complaint.viewerHasSupported
            ? 'not-yet'
            : check?.kind === 'pending' ? check.state.phase : 'idle',
          supportConfirmed: supportCheck && !complaint.viewerIsAuthor && complaint.viewerHasSupported,
        });
        if (check) this.emitSupportState(complaint);
        if (complaint.viewerHasReported && this.reportPhase() === 'uncertain') {
          this.reportPhase.set('confirmed');
        }
        const { hasPendingReports, viewerHasReported } = complaint;
        this.reportStateChange.emit({ id, hasPendingReports, viewerHasReported });
        if (complaint.status === 'RESOLVED') this.resolutionRead.emit(id);
      },
      failed,
    );
  }

  private emitSupportState({ id, supportsCount, viewerHasSupported, viewerIsAuthor }: ResidentCard): void {
    this.supportStateChange.emit({ id, supportsCount, viewerHasSupported, viewerIsAuthor });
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
    this.focusUnavailable();
  }

  private focusUnavailable(): void {
    const scope = this.scope();
    afterNextRender(
      () => {
        if (scope?.current() && this.document.activeElement === this.document.body)
          this.unavailable()?.nativeElement.focus();
      },
      { injector: this.injector },
    );
  }

  private focusReportFeedback(event: Event): void {
    const active = this.document.activeElement;
    if (event.target instanceof HTMLElement &&
        (event.target.contains(active) || active?.contains(event.target))) {
      this.reportFeedback()?.nativeElement.focus();
    }
  }

  private focusReportControl(control: () => ElementRef<HTMLElement> | undefined): void {
    const scope = this.scope();
    const active = this.document.activeElement;
    afterNextRender(() => {
      if (scope?.current() &&
          (this.document.activeElement === active || this.document.activeElement === this.document.body)) {
        control()?.nativeElement.focus();
      }
    }, { injector: this.injector });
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
