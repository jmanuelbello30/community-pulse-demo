import { Injectable, OnDestroy, computed, inject, signal } from '@angular/core';
import { EMPTY, Observable, Subscription, expand, filter, map, of, switchMap, take } from 'rxjs';
import { GraphqlOperationError, GraphqlRequestError } from '../../core/graphql/errors';
import { FailureKind, describeFailure } from '../../core/graphql/failure';
import { ComplaintStatus } from '../../shared/model/complaint-types';
import { statusLabel } from '../../shared/ui/chips';
import {
  HISTORY_PAGE_SIZE,
  ComplaintReport,
  HistoryPage,
  ManagedComplaint,
  ManagedDetail,
  ManagementApi,
  REPORT_STATUS_LABELS,
  ReportDecision,
  ReportsPage,
  StatusChange,
} from './management-api';
import { FieldProblem, countChars, noteProblem, reasonProblem } from './management-validation';
import { ManagementSync } from './management-sync';
import { UnsavedSource, UnsavedWork } from './unsaved-work';

export interface HistoryView {
  readonly entries: readonly StatusChange[];
  readonly hasMore: boolean;
  readonly cursor: string | null;
  readonly loadingMore: boolean;
  readonly loadFailed: boolean;
  /** The last refresh of the history failed: what is shown may be missing recent changes. */
  readonly stale: boolean;
}

export type DetailState =
  | { readonly kind: 'loading' }
  | { readonly kind: 'error'; readonly failure: FailureKind }
  | { readonly kind: 'ready'; readonly complaint: ManagedComplaint; readonly history: HistoryView; readonly reports: ReportsView };

interface ReportsView extends ReportsPage {
  readonly loadingMore: boolean;
  readonly loadFailed: boolean;
}

interface ReportConfirmation {
  readonly reportId: string;
  readonly decision: ReportDecision;
}

type ActionKind = 'status' | 'hide' | 'restore';
type Submission = ActionKind | ReportConfirmation;
export type Dialog = 'hide' | 'restore' | null;

export interface Feedback {
  readonly tone: 'success' | 'info' | 'error';
  readonly text: string;
}

type Conflict = 'report-resolved' | 'complaint-resolved';

/** A submission that needs a read before another write (unknown outcome or stale state). */
export interface Uncertain {
  readonly action: Submission;
  readonly conflict?: Conflict;
  readonly checking: boolean;
  readonly checkFailed: boolean;
}

export interface StatusDraft {
  readonly status: ComplaintStatus;
  readonly note: string;
}

export interface FieldErrors {
  readonly note: FieldProblem | null;
  readonly reason: FieldProblem | null;
}

const NO_ERRORS: FieldErrors = { note: null, reason: null };

function historyFrom(page: HistoryPage): HistoryView {
  return {
    entries: page.entries,
    hasMore: page.hasNextPage,
    cursor: page.endCursor,
    loadingMore: false,
    loadFailed: false,
    stale: false,
  };
}

function mergeReports(previous: ReportsPage, next: ReportsPage): ReportsPage {
  const known = new Set(previous.entries.map((entry) => entry.id));
  return { ...next, entries: [...previous.entries, ...next.entries.filter((entry) => !known.has(entry.id))] };
}

function field(details: Readonly<Record<string, readonly string[]>> | null, key: string): FieldProblem | null {
  const problems = details?.[key] ?? [];
  if (problems.includes('too_long')) {
    return 'too_long';
  }
  return problems.includes('blank') ? 'blank' : null;
}

/**
 * State of the complaint being managed: detail, paginated history and reports, drafts and
 * mutations. Rules it enforces:
 * - one submission per complaint at a time, and never an automatic retry;
 * - a response only touches the complaint it was sent for;
 * - after a network or server failure the outcome is uncertain: nothing can be
 *   submitted until the current state is checked;
 * - the history is only reset to the first page (and says so) after a change.
 */
@Injectable()
export class ManagementDetailStore implements OnDestroy, UnsavedSource {
  private readonly api = inject(ManagementApi);
  private readonly work = inject(UnsavedWork);
  private readonly sync = inject(ManagementSync);

  private currentId: string | null = null;
  private detailSubscription: Subscription | null = null;
  private detailRequest = 0;
  /** Bumped whenever the history is replaced, so a late "load more" cannot append to a new history. */
  private historyGeneration = 0;
  private reportsSubscription: Subscription | null = null;
  private checkSubscription: Subscription | null = null;
  private readonly inFlight = new Map<string, Subscription>();

  private readonly stateSignal = signal<DetailState>({ kind: 'loading' });
  readonly state = this.stateSignal.asReadonly();

  private readonly draftSignal = signal<StatusDraft | null>(null);
  readonly draft = this.draftSignal.asReadonly();

  private readonly dialogSignal = signal<Dialog>(null);
  readonly dialog = this.dialogSignal.asReadonly();
  private readonly reportConfirmationSignal = signal<ReportConfirmation | null>(null);
  readonly reportConfirmation = this.reportConfirmationSignal.asReadonly();
  private readonly reasonSignal = signal('');
  readonly reason = this.reasonSignal.asReadonly();

  private readonly feedbackSignal = signal<Feedback | null>(null);
  readonly feedback = this.feedbackSignal.asReadonly();
  private readonly historyNoticeSignal = signal<string | null>(null);
  readonly historyNotice = this.historyNoticeSignal.asReadonly();

  private readonly fieldErrorsSignal = signal<FieldErrors>(NO_ERRORS);
  readonly fieldErrors = this.fieldErrorsSignal.asReadonly();

  private readonly forbiddenSignal = signal(false);
  readonly forbidden = this.forbiddenSignal.asReadonly();

  private readonly uncertainSignal = signal<Uncertain | null>(null);
  readonly uncertain = this.uncertainSignal.asReadonly();

  private readonly pendingIds = signal<ReadonlySet<string>>(new Set());
  private readonly idSignal = signal<string | null>(null);

  /** The complaint on screen has a submission in flight. */
  readonly submitting = computed(() => {
    const id = this.idSignal();
    return id !== null && this.pendingIds().has(id);
  });

  /** Nothing can be submitted while sending, uncertain, or without permission. */
  readonly blocked = computed(() => this.submitting() || this.uncertainSignal() !== null || this.forbiddenSignal());

  readonly noteLength = computed(() => countChars(this.draftSignal()?.note ?? ''));
  readonly reasonLength = computed(() => countChars(this.reasonSignal()));

  /** Live problems while typing plus the ones the server reported, per field. */
  readonly problems = computed<FieldErrors>(() => {
    const draft = this.draftSignal();
    return {
      note: this.fieldErrorsSignal().note ?? (draft === null ? null : noteProblem(draft.note, draft.status === 'RESOLVED')),
      reason: this.fieldErrorsSignal().reason,
    };
  });

  constructor() {
    this.work.attach(this);
  }

  // ---- UnsavedSource ----

  hasDraft(): boolean {
    const state = this.stateSignal();
    const draft = this.draftSignal();
    if (state.kind !== 'ready') {
      return false;
    }
    return (
      (draft !== null && (draft.status !== state.complaint.status || draft.note.trim() !== '')) ||
      this.reasonSignal().trim() !== ''
    );
  }

  isPending(): boolean {
    return this.submitting();
  }

  // ---- Loading ----

  /** Shows complaint `id`: previous drafts, messages and dialogs belong to the previous one. */
  load(id: string): void {
    this.currentId = id;
    this.idSignal.set(id);
    this.resetForm();
    this.fetch(id);
  }

  reload(): void {
    if (this.currentId !== null) {
      this.load(this.currentId);
    }
  }

  private resetForm(): void {
    this.draftSignal.set(null);
    this.dialogSignal.set(null);
    this.reportConfirmationSignal.set(null);
    this.reasonSignal.set('');
    this.feedbackSignal.set(null);
    this.historyNoticeSignal.set(null);
    this.fieldErrorsSignal.set(NO_ERRORS);
    this.forbiddenSignal.set(false);
    this.uncertainSignal.set(null);
  }

  private fetch(id: string): void {
    this.detailSubscription?.unsubscribe();
    this.reportsSubscription?.unsubscribe();
    this.checkSubscription?.unsubscribe();
    const request = ++this.detailRequest;
    this.historyGeneration++;
    this.stateSignal.set({ kind: 'loading' });
    this.detailSubscription = this.api.detail(id).subscribe({
      next: (detail) => {
        if (request !== this.detailRequest) {
          return;
        }
        this.applyDetail(detail);
        if (detail.complaint.status !== 'RESOLVED') {
          this.draftSignal.set({ status: detail.complaint.status, note: '' });
        }
      },
      error: (error: unknown) => {
        if (request === this.detailRequest) {
          this.stateSignal.set({ kind: 'error', failure: describeFailure(error) });
        }
      },
    });
  }

  private applyDetail(detail: ManagedDetail): void {
    if (detail.complaint.status === 'RESOLVED') {
      this.clearStatusDraft();
    }
    this.stateSignal.set({
      kind: 'ready',
      complaint: detail.complaint,
      history: historyFrom(detail.history),
      reports: { ...detail.reports, loadingMore: false, loadFailed: false },
    });
  }

  loadMoreReports(): void {
    const state = this.stateSignal();
    if (state.kind !== 'ready' || this.blocked() || state.reports.loadingMore ||
        !state.reports.hasNextPage || state.reports.endCursor === null) {
      return;
    }
    this.patchReports({ loadingMore: true, loadFailed: false });
    this.reportsSubscription = this.api.reportsAfter(state.complaint.id, state.reports.endCursor).subscribe({
      next: (page) => {
        const current = this.stateSignal();
        if (current.kind === 'ready') {
          this.patchReports({ ...mergeReports(current.reports, page), loadingMore: false });
        }
      },
      error: () => this.patchReports({ loadingMore: false, loadFailed: true }),
    });
  }

  private patchReports(patch: Partial<ReportsView>): void {
    this.stateSignal.update((state) => state.kind === 'ready'
      ? { ...state, reports: { ...state.reports, ...patch } }
      : state);
  }

  // ---- History ----

  loadMoreHistory(): void {
    const state = this.stateSignal();
    const id = this.currentId;
    if (state.kind !== 'ready' || id === null || state.history.loadingMore || !state.history.hasMore) {
      return;
    }
    const cursor = state.history.cursor;
    if (cursor === null) {
      return;
    }
    const generation = this.historyGeneration;
    this.historyNoticeSignal.set(null);
    this.patchHistory({ loadingMore: true, loadFailed: false });
    this.api.historyAfter(id, cursor).subscribe({
      next: (page) => {
        if (generation !== this.historyGeneration || id !== this.currentId) {
          return;
        }
        const current = this.stateSignal();
        if (current.kind !== 'ready') {
          return;
        }
        // Cursors are positional: never trust that two pages do not overlap.
        const known = new Set(current.history.entries.map((entry) => entry.id));
        const fresh = page.entries.filter((entry) => !known.has(entry.id));
        this.patchHistory({
          entries: [...current.history.entries, ...fresh],
          hasMore: page.hasNextPage,
          cursor: page.endCursor,
          loadingMore: false,
        });
      },
      error: () => {
        if (generation === this.historyGeneration && id === this.currentId) {
          this.patchHistory({ loadingMore: false, loadFailed: true });
        }
      },
    });
  }

  private patchHistory(patch: Partial<HistoryView>): void {
    const state = this.stateSignal();
    if (state.kind === 'ready') {
      this.stateSignal.set({ ...state, history: { ...state.history, ...patch } });
    }
  }

  /**
   * Replaces the history with the first page of the server. Whatever was loaded
   * beyond it (and its cursors) is dropped, and the user is told.
   */
  refreshHistory(): void {
    const id = this.currentId;
    const state = this.stateSignal();
    if (id === null || state.kind !== 'ready' || this.uncertain() !== null) {
      return;
    }
    const previous = state.history.entries.length;
    const generation = ++this.historyGeneration;
    this.patchHistory({ loadingMore: false, loadFailed: false });
    this.api.detail(id).subscribe({
      next: (detail) => {
        if (generation !== this.historyGeneration || id !== this.currentId) {
          return;
        }
        // An overlapping write may already have newer complaint and report fields.
        this.patchHistory(historyFrom(detail.history));
        this.historyNoticeSignal.set(
          previous > HISTORY_PAGE_SIZE
            ? `Historial actualizado: se muestran de nuevo los primeros ${HISTORY_PAGE_SIZE} cambios. Usa «Cargar más cambios» para ver el resto.`
            : null,
        );
      },
      error: () => {
        if (generation === this.historyGeneration && id === this.currentId) {
          this.patchHistory({ stale: true });
        }
      },
    });
  }

  // ---- Drafts ----

  setStatus(status: ComplaintStatus): void {
    const draft = this.draftSignal();
    if (draft !== null) {
      this.draftSignal.set({ ...draft, status });
      this.fieldErrorsSignal.update((errors) => ({ ...errors, note: null }));
    }
  }

  setNote(note: string): void {
    const draft = this.draftSignal();
    if (draft !== null) {
      this.draftSignal.set({ ...draft, note });
      this.fieldErrorsSignal.update((errors) => ({ ...errors, note: null }));
    }
  }

  setReason(reason: string): void {
    this.reasonSignal.set(reason);
    this.fieldErrorsSignal.update((errors) => ({ ...errors, reason: null }));
  }

  private clearStatusDraft(): void {
    this.draftSignal.set(null);
    this.fieldErrorsSignal.update((errors) => ({ ...errors, note: null }));
  }

  openDialog(dialog: Exclude<Dialog, null>): void {
    if (this.blocked()) {
      return;
    }
    this.cancelReportConfirmation();
    this.dialogSignal.set(dialog);
  }

  /** The user gives up: the dialog closes and the reason typed is discarded. */
  cancelDialog(): void {
    if (!this.submitting()) {
      this.dialogSignal.set(null);
      this.reasonSignal.set('');
      this.fieldErrorsSignal.update((errors) => ({ ...errors, reason: null }));
    }
  }

  // ---- Mutations ----

  openReportConfirmation(reportId: string, decision: ReportDecision): boolean {
    const state = this.stateSignal();
    if (state.kind !== 'ready' || this.blocked() || this.dialog() !== null ||
        !state.reports.entries.some((report) => report.id === reportId && report.status === 'PENDING')) {
      return false;
    }
    this.reportConfirmationSignal.set({ reportId, decision });
    return true;
  }

  cancelReportConfirmation(): void {
    this.reportConfirmationSignal.set(null);
  }

  resolveReport(): void {
    const state = this.stateSignal();
    const action = this.reportConfirmation();
    if (state.kind !== 'ready' || action === null || this.blocked() ||
        !state.reports.entries.some((report) => report.id === action.reportId && report.status === 'PENDING')) {
      return;
    }
    const id = state.complaint.id;
    this.run(action, id, this.api.resolveReport(id, action.reportId, action.decision), ({ complaint, report }) => {
      this.applyComplaint(complaint);
      const current = this.stateSignal();
      if (current.kind === 'ready') {
        this.patchReports({ entries: current.reports.entries.map((entry) => entry.id === report.id ? report : entry) });
      }
      this.feedbackSignal.set({
        tone: 'success',
        text: report.status === 'DISMISSED' ? 'Denuncia descartada.' : 'Denuncia confirmada. El reclamo está oculto.',
      });
    });
  }

  saveStatus(): void {
    const state = this.stateSignal();
    const draft = this.draftSignal();
    if (state.kind !== 'ready' || state.complaint.status === 'RESOLVED' ||
        draft === null || this.blocked() || draft.status === state.complaint.status) {
      return;
    }
    const problem = noteProblem(draft.note, draft.status === 'RESOLVED');
    if (problem !== null) {
      this.fieldErrorsSignal.update((errors) => ({ ...errors, note: problem }));
      return;
    }
    const note = draft.note.trim() === '' ? null : draft.note.trim();
    const target = draft.status;
    this.run('status', state.complaint.id, this.api.updateStatus(state.complaint.id, target, note), (update) => {
      this.applyComplaint(update.complaint);
      if (update.complaint.status !== 'RESOLVED') {
        this.draftSignal.set({ status: update.complaint.status, note: '' });
      }
      if (update.change === null) {
        this.feedbackSignal.set({
          tone: 'info',
          text: `El reclamo ya estaba en «${statusLabel(update.complaint.status)}». No se registró ningún cambio y la nota no se guardó.`,
        });
      } else {
        this.feedbackSignal.set({
          tone: 'success',
          text: `Estado actualizado: ahora está «${statusLabel(update.complaint.status)}».`,
        });
      }
      if (update.change !== null || update.complaint.status === 'RESOLVED') {
        this.refreshHistory();
      }
    });
  }

  hide(): void {
    const state = this.stateSignal();
    if (state.kind !== 'ready' || this.blocked()) {
      return;
    }
    const problem = reasonProblem(this.reasonSignal());
    if (problem !== null) {
      this.fieldErrorsSignal.update((errors) => ({ ...errors, reason: problem }));
      return;
    }
    const reason = this.reasonSignal().trim();
    this.run('hide', state.complaint.id, this.api.hide(state.complaint.id, reason), (complaint) => {
      this.applyComplaint(complaint);
      this.dialogSignal.set(null);
      this.reasonSignal.set('');
      const kept = complaint.hiding !== null && complaint.hiding.reason !== reason;
      this.feedbackSignal.set({
        tone: kept ? 'info' : 'success',
        text: kept
          ? 'El reclamo ya estaba oculto: se conservaron el motivo y la fecha originales.'
          : 'Reclamo oculto. Ya no aparece en las consultas públicas ni en el resumen de reclamos visibles; sigue disponible aquí.',
      });
    });
  }

  restore(): void {
    const state = this.stateSignal();
    if (state.kind !== 'ready' || this.blocked()) {
      return;
    }
    this.run('restore', state.complaint.id, this.api.restore(state.complaint.id), (complaint) => {
      this.applyComplaint(complaint);
      this.dialogSignal.set(null);
      this.feedbackSignal.set({
        tone: 'success',
        text: 'Reclamo restaurado. Vuelve a estar disponible para los residentes.',
      });
    });
  }

  /**
   * Runs one mutation. There is no retry: a repeated request could be a second
   * attempt of something that already happened. The result only touches the
   * screen if the same complaint is still shown; the list is always refreshed.
   */
  private run<T>(action: Submission, id: string, request: Observable<T>, onSuccess: (result: T) => void): void {
    if (this.inFlight.has(id) || this.blocked()) {
      return;
    }
    this.feedbackSignal.set(null);
    this.historyNoticeSignal.set(null);
    this.fieldErrorsSignal.set(NO_ERRORS);
    this.cancelReportConfirmation();
    this.markPending(id, true);
    let settled = false;
    const subscription = request.subscribe({
      next: (result) => {
        settled = true;
        this.finish(id);
        if (id === this.currentId) {
          onSuccess(result);
        }
        this.sync.changed$.next(id);
      },
      error: (error: unknown) => {
        this.finish(id);
        const conflict = resolutionConflict(action, error);
        if (id === this.currentId) {
          this.fail(action, error, conflict);
        } else if (conflict !== null) {
          this.sync.changed$.next(id);
        }
      },
      complete: () => {
        if (!settled) {
          this.finish(id);
        }
      },
    });
    // A synchronous answer has already cleared the flag; do not keep a finished request.
    if (this.pendingIds().has(id)) {
      this.inFlight.set(id, subscription);
    }
  }

  private finish(id: string): void {
    this.inFlight.delete(id);
    this.markPending(id, false);
  }

  private markPending(id: string, pending: boolean): void {
    this.pendingIds.update((current) => {
      const next = new Set(current);
      if (pending) {
        next.add(id);
      } else {
        next.delete(id);
      }
      return next;
    });
  }

  private applyComplaint(complaint: ManagedComplaint): void {
    const state = this.stateSignal();
    if (state.kind === 'ready' && state.complaint.id === complaint.id) {
      if (complaint.status === 'RESOLVED') {
        this.clearStatusDraft();
      }
      this.stateSignal.set({ ...state, complaint });
    }
  }

  private fail(action: Submission, error: unknown, conflict: Conflict | null): void {
    if (conflict !== null) {
      if (conflict === 'complaint-resolved') {
        this.clearStatusDraft();
      }
      this.uncertainSignal.set({ action, conflict, checking: false, checkFailed: false });
      this.checkCurrentState();
      return;
    }
    if (error instanceof GraphqlRequestError) {
      // The request may or may not have reached the database: do not claim either.
      this.dialogSignal.set(null);
      this.uncertainSignal.set({ action, checking: false, checkFailed: false });
      return;
    }
    if (error instanceof GraphqlOperationError) {
      switch (error.code) {
        case 'VALIDATION_ERROR': {
          const note = field(error.details, 'note');
          const reason = field(error.details, 'reason');
          if (note !== null || reason !== null) {
            this.fieldErrorsSignal.set({ note, reason });
            return;
          }
          break;
        }
        case 'FORBIDDEN':
          this.forbiddenSignal.set(true);
          this.dialogSignal.set(null);
          return;
        case 'NOT_FOUND':
          this.dialogSignal.set(null);
          this.stateSignal.set({ kind: 'error', failure: 'not-found' });
          return;
        default:
          break;
      }
    }
    this.feedbackSignal.set({
      tone: 'error',
      text: 'No se pudo completar la acción. Lo que escribiste sigue en el formulario.',
    });
  }

  /** Reads the complaint again, replacing it and the history and keeping any still-editable draft. */
  checkCurrentState(): void {
    const id = this.currentId;
    const uncertain = this.uncertainSignal();
    if (id === null || uncertain === null || uncertain.checking) {
      return;
    }
    const checking = { ...uncertain, checking: true, checkFailed: false };
    this.uncertainSignal.set(checking);
    const draft = this.draftSignal();
    this.historyGeneration++;
    this.reportsSubscription?.unsubscribe();
    this.patchHistory({ loadingMore: false });
    this.patchReports({ loadingMore: false });
    const action = uncertain.action;
    this.checkSubscription = this.api.detail(id).pipe(
      switchMap((detail) => typeof action === 'string' ? of(detail) : this.findReport(id, detail, action.reportId)),
    ).subscribe({
      next: (detail) => {
        if (this.uncertain() !== checking) {
          return;
        }
        const report = typeof action === 'string' ? undefined : detail.reports.entries.find((entry) => entry.id === action.reportId);
        if ((uncertain.conflict === 'report-resolved' && report?.status === 'PENDING') ||
            (uncertain.conflict === 'complaint-resolved' && detail.complaint.status !== 'RESOLVED')) {
          this.uncertainSignal.set({ ...uncertain, checking: false, checkFailed: true });
          return;
        }
        this.historyGeneration++;
        this.applyDetail(detail);
        this.uncertainSignal.set(null);
        const text = uncertain.conflict === 'complaint-resolved'
          ? 'El reclamo ya había sido resuelto. No se aplicó el cambio de estado ni se guardó la nota.'
          : typeof action === 'string'
            ? describeCheck(action, detail.complaint, draft)
            : describeReportCheck(report, uncertain.conflict === 'report-resolved');
        this.feedbackSignal.set({ tone: 'info', text });
        this.sync.changed$.next(id);
      },
      error: () => {
        if (this.uncertain() === checking) {
          this.uncertainSignal.set({ ...uncertain, checking: false, checkFailed: true });
        }
      },
    });
  }

  private findReport(id: string, detail: ManagedDetail, reportId: string): Observable<ManagedDetail> {
    const visited = new Set<string>();
    const done = (page: ReportsPage): boolean => !page.hasNextPage || page.entries.some((entry) => entry.id === reportId);
    return of(detail.reports).pipe(
      expand((page) => {
        const cursor = page.endCursor;
        if (done(page) || cursor === null) {
          return EMPTY;
        }
        if (visited.has(cursor)) {
          throw new Error('Repeated reports cursor');
        }
        visited.add(cursor);
        return this.api.reportsAfter(id, cursor).pipe(map((next) => mergeReports(page, next)));
      }),
      filter(done),
      take(1),
      map((reports) => ({ ...detail, reports })),
    );
  }

  ngOnDestroy(): void {
    this.detailRequest++;
    this.historyGeneration++;
    this.detailSubscription?.unsubscribe();
    this.reportsSubscription?.unsubscribe();
    this.checkSubscription?.unsubscribe();
    this.inFlight.forEach((subscription) => subscription.unsubscribe());
    this.inFlight.clear();
    this.work.detach(this);
  }
}

function resolutionConflict(action: Submission, error: unknown): Conflict | null {
  if (error instanceof GraphqlOperationError) {
    if (action === 'status' && error.code === 'COMPLAINT_RESOLVED') {
      return 'complaint-resolved';
    }
    if (typeof action !== 'string' && error.code === 'REPORT_ALREADY_RESOLVED') {
      return 'report-resolved';
    }
  }
  return null;
}

function describeReportCheck(report: ComplaintReport | undefined, alreadyResolved = false): string {
  if (report === undefined) {
    return 'La denuncia ya no aparece en el detalle del reclamo.';
  }
  if (report.status === 'PENDING') {
    return 'La denuncia sigue pendiente. Si el envío anterior sigue en curso en el servidor, podría reflejarse más tarde.';
  }
  const current = `Estado actual de la denuncia: ${REPORT_STATUS_LABELS[report.status]}.`;
  return alreadyResolved
    ? `La denuncia ya había sido resuelta. ${current}`
    : `${current} No podemos saber si la resolvió el envío anterior u otra acción.`;
}

function describeCheck(action: ActionKind, complaint: ManagedComplaint, draft: StatusDraft | null): string {
  const later = 'Si el envío anterior sigue en curso en el servidor, podría reflejarse más tarde.';
  switch (action) {
    case 'status':
      if (complaint.status === 'RESOLVED') {
        return 'El reclamo figura como resuelto. No podemos saber si lo cerró el envío anterior u otra acción.';
      }
      return draft !== null && draft.status === complaint.status
        ? `Estado actual: «${statusLabel(complaint.status)}». No podemos saber si lo aplicó el envío anterior u otra acción. Tu nota sigue en el formulario.`
        : `Estado actual: «${statusLabel(complaint.status)}». El cambio que intentaste no aparece reflejado. ${later}`;
    case 'hide':
      return complaint.hiding !== null
        ? 'El reclamo figura como oculto. No podemos saber si lo ocultó el envío anterior u otra acción.'
        : `El reclamo figura como visible. ${later}`;
    case 'restore':
      return complaint.hiding === null
        ? 'El reclamo figura como visible. No podemos saber si lo restauró el envío anterior u otra acción.'
        : `El reclamo sigue oculto. ${later}`;
  }
}
