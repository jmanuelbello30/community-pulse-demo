import {
  ChangeDetectionStrategy,
  Component,
  ElementRef,
  Injector,
  afterNextRender,
  computed,
  effect,
  inject,
  untracked,
  viewChild,
} from '@angular/core';
import { toSignal } from '@angular/core/rxjs-interop';
import { ActivatedRoute, RouterLink } from '@angular/router';
import { map } from 'rxjs';
import { formatInstantDate, formatInstantDateTime } from '../../core/period/calendar-date';
import { COMPLAINT_STATUSES, ComplaintStatus } from '../../shared/model/complaint-types';
import { CategoryChipComponent, StatusChipComponent, SupportsChipComponent, statusLabel } from '../../shared/ui/chips';
import { IconComponent } from '../../shared/ui/icon';
import { ModalComponent } from '../../shared/ui/modal';
import { StateMessageComponent } from '../../shared/ui/state-message';
import { ManagementDetailStore } from './detail-store';
import { REPORT_REASON_LABELS, REPORT_STATUS_LABELS, ReportDecision } from './management-api';
import { parseListQuery, matchesFilters } from './management-query';
import { FieldProblem, NOTE_MAX_LENGTH, REASON_MAX_LENGTH } from './management-validation';

@Component({
  selector: 'cp-management-detail',
  imports: [
    RouterLink,
    IconComponent,
    ModalComponent,
    StateMessageComponent,
    CategoryChipComponent,
    StatusChipComponent,
    SupportsChipComponent,
  ],
  providers: [ManagementDetailStore],
  changeDetection: ChangeDetectionStrategy.OnPush,
  templateUrl: './management-detail.html',
  styleUrl: './management-detail.scss',
})
export class ManagementDetail {
  protected readonly store = inject(ManagementDetailStore);
  private readonly route = inject(ActivatedRoute);
  private readonly injector = inject(Injector);

  private readonly heading = viewChild<ElementRef<HTMLElement>>('heading');
  private readonly manageButton = viewChild<ElementRef<HTMLElement>>('manageButton');
  private readonly reportsHeading = viewChild<ElementRef<HTMLElement>>('reportsHeading');
  private readonly reportCancel = viewChild<ElementRef<HTMLButtonElement>>('reportCancel');
  private readonly checkHeading = viewChild<ElementRef<HTMLElement>>('checkHeading');
  private readonly feedbackMessage = viewChild<ElementRef<HTMLElement>>('feedbackMessage');
  private reportTrigger: HTMLButtonElement | null = null;

  protected readonly statuses = COMPLAINT_STATUSES;
  protected readonly statusLabel = statusLabel;
  protected readonly noteMax = NOTE_MAX_LENGTH;
  protected readonly reasonMax = REASON_MAX_LENGTH;
  protected readonly reportReasonLabels = REPORT_REASON_LABELS;
  protected readonly reportStatusLabels = REPORT_STATUS_LABELS;

  private readonly id = toSignal(this.route.paramMap.pipe(map((params) => params.get('id') ?? '')), {
    initialValue: '',
  });
  private readonly filters = toSignal(this.route.queryParamMap.pipe(map((params) => parseListQuery(params).query)), {
    requireSync: true,
  });

  private readonly ready = computed(() => {
    const state = this.store.state();
    return state.kind === 'ready' ? state : null;
  });

  /** The complaint no longer belongs in the list with the filters in the URL. */
  protected readonly outsideFilters = computed(() => {
    const ready = this.ready();
    return ready !== null && !matchesFilters({ ...ready.complaint, hidden: ready.complaint.hiding !== null }, this.filters());
  });

  protected readonly reopening = computed(() => {
    const ready = this.ready();
    const draft = this.store.draft();
    return ready !== null && draft !== null && ready.complaint.status === 'RESOLVED' && draft.status !== 'RESOLVED';
  });

  protected readonly canSave = computed(() => {
    const ready = this.ready();
    const draft = this.store.draft();
    return (
      ready !== null &&
      draft !== null &&
      draft.status !== ready.complaint.status &&
      !this.store.blocked() &&
      this.store.problems().note === null
    );
  });

  private readonly isHidden = computed(() => {
    const ready = this.ready();
    return ready !== null && ready.complaint.hiding !== null;
  });

  constructor() {
    effect(() => {
      const id = this.id();
      this.reportTrigger = null;
      untracked(() => this.store.load(id));
    });

    // Focus the heading once per complaint, never on later updates of the same one.
    let focusedFor: string | null = null;
    effect(() => {
      const state = this.store.state();
      const id = this.id();
      if (state.kind === 'loading') {
        focusedFor = null;
      } else if (focusedFor !== id) {
        focusedFor = id;
        untracked(() => afterNextRender(() => this.heading()?.nativeElement.focus(), { injector: this.injector }));
      }
    });

    // Hiding and restoring swap the action button: keep the keyboard focus on the new one.
    let wasHidden: boolean | null = null;
    effect(() => {
      const hidden = this.isHidden();
      if (wasHidden !== null && wasHidden !== hidden) {
        untracked(() => {
          const reportsHeading = this.reportsHeading()?.nativeElement;
          if (this.store.uncertain() === null && reportsHeading?.ownerDocument.activeElement !== reportsHeading) {
            this.afterRender(() => this.manageButton()?.nativeElement.focus());
          }
        });
      }
      wasHidden = this.ready() === null ? null : hidden;
    });

    let hadCheck = false;
    effect(() => {
      const check = this.store.uncertain();
      if (check !== null && (!hadCheck || check.checkFailed)) {
        untracked(() => this.afterRender(() => this.checkHeading()?.nativeElement.focus()));
      } else if (check === null && hadCheck) {
        untracked(() => this.afterRender(() => this.feedbackMessage()?.nativeElement.focus()));
      }
      hadCheck = check !== null;
    });
  }

  private afterRender(callback: () => void): void {
    afterNextRender(callback, { injector: this.injector });
  }

  protected openReportConfirmation(reportId: string, decision: ReportDecision, trigger: HTMLButtonElement): void {
    if (this.store.openReportConfirmation(reportId, decision)) {
      this.reportTrigger = trigger;
      this.afterRender(() => this.reportCancel()?.nativeElement.focus());
    }
  }

  protected cancelReportConfirmation(): void {
    const trigger = this.reportTrigger;
    this.reportTrigger = null;
    this.store.cancelReportConfirmation();
    this.afterRender(() => trigger?.focus());
  }

  protected submitReport(): void {
    this.reportTrigger = null;
    this.reportsHeading()?.nativeElement.focus();
    this.store.resolveReport();
  }

  protected date(isoDateTime: string): string {
    return formatInstantDate(isoDateTime);
  }

  protected dateTime(isoDateTime: string): string {
    return formatInstantDateTime(isoDateTime);
  }

  protected onStatus(event: Event): void {
    const target = event.target;
    if (!(target instanceof HTMLSelectElement)) {
      return;
    }
    const status: ComplaintStatus | undefined = COMPLAINT_STATUSES.find((candidate) => candidate === target.value);
    if (status !== undefined) {
      this.store.setStatus(status);
    }
  }

  protected onNote(event: Event): void {
    if (event.target instanceof HTMLTextAreaElement) {
      this.store.setNote(event.target.value);
    }
  }

  protected onReason(event: Event): void {
    if (event.target instanceof HTMLTextAreaElement) {
      this.store.setReason(event.target.value);
    }
  }

  protected problemText(problem: FieldProblem, field: 'note' | 'reason'): string {
    if (problem === 'blank') {
      return 'Escribe el motivo: es obligatorio.';
    }
    return `${field === 'note' ? 'La nota' : 'El motivo'} no puede superar los 500 caracteres.`;
  }

  protected submitStatus(event: Event): void {
    event.preventDefault();
    this.store.saveStatus();
  }

  protected submitHide(event: Event): void {
    event.preventDefault();
    this.store.hide();
  }
}
