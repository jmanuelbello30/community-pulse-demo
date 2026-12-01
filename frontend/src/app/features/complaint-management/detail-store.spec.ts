import { provideHttpClient, withInterceptors } from '@angular/common/http';
import { HttpTestingController, TestRequest, provideHttpClientTesting } from '@angular/common/http/testing';
import { TestBed } from '@angular/core/testing';
import { throwError } from 'rxjs';
import { SessionIdentity } from '../../core/auth/session-identity';
import { authInterceptor } from '../../core/graphql/auth.interceptor';
import { GraphqlOperationError } from '../../core/graphql/errors';
import {
  expectOperation,
  pending,
  replyData,
  replyError,
  replyNetworkFailure,
  variablesOf,
} from '../../../testing/graphql-testing';
import {
  changeNode,
  detailData,
  hidePayload,
  hiddenFields,
  historyData,
  reportNode,
  reportPage,
  resolvePayload,
  restorePayload,
  statusPayload,
} from './management-test-fixtures';
import { DetailState, ManagementDetailStore } from './detail-store';
import { ManagementApi } from './management-api';
import { ManagementSync } from './management-sync';
import { UnsavedWork } from './unsaved-work';

const TOKEN_KEY = 'community-pulse.session-token';

function changes(from: number, count: number): Record<string, unknown>[] {
  return Array.from({ length: count }, (_, index) => changeNode(String(from + index)));
}

describe('ManagementDetailStore', () => {
  let http: HttpTestingController;
  let store: ManagementDetailStore;
  let sync: string[];

  beforeEach(() => {
    sessionStorage.clear();
    sessionStorage.setItem(TOKEN_KEY, 'token-a');
    TestBed.configureTestingModule({
      providers: [provideHttpClient(withInterceptors([authInterceptor])), provideHttpClientTesting(), ManagementDetailStore],
    });
    http = TestBed.inject(HttpTestingController);
    store = TestBed.inject(ManagementDetailStore);
    sync = [];
    TestBed.inject(ManagementSync).changed$.subscribe((id) => sync.push(id));
  });

  afterEach(() => http.verify());

  function ready(): Extract<DetailState, { kind: 'ready' }> {
    const state = store.state();
    if (state.kind !== 'ready') {
      throw new Error(`Expected ready, got ${state.kind}`);
    }
    return state;
  }

  function open(
    complaint: Record<string, unknown> = {},
    history: readonly Record<string, unknown>[] = [],
    info: Record<string, unknown> = {},
  ): void {
    const id = typeof complaint['id'] === 'string' ? complaint['id'] : '12';
    store.load(id);
    replyData(expectOperation(http, 'AdminComplaintDetail'), detailData(complaint, history, info));
  }

  describe('loading', () => {
    it('reads the complaint with the first ten changes', () => {
      store.load('12');
      const request = expectOperation(http, 'AdminComplaintDetail');
      expect(variablesOf(request)).toEqual({ id: '12', first: 10 });
      replyData(request, detailData({}, [changeNode('1', { note: 'Revisión agendada' })]));
      expect(ready().complaint.title).toBe('Filtración en el estacionamiento');
      expect(ready().history.entries.map((entry) => entry.note)).toEqual(['Revisión agendada']);
      expect(store.draft()).toEqual({ status: 'NEW', note: '' });
    });

    it('shows no author, hider or changer for an anonymous complaint even if they arrive', () => {
      open(
        { anonymous: true, status: 'IN_REVIEW', ...hiddenFields(), author: { name: 'Ana', unit: 'A-1' } },
        [changeNode('1', { changedBy: { name: 'Marcos Vidal' } })],
      );
      expect(ready().complaint.author).toBeNull();
      expect(ready().complaint.hiding?.by).toBeNull();
      expect(ready().complaint.hiding?.reason).toBe('Contenido repetido');
      expect(ready().history.entries[0]?.changedBy).toBeNull();
    });

    it('keeps the hider of a non-anonymous hidden complaint', () => {
      open(hiddenFields());
      expect(ready().complaint.hiding).toEqual({
        reason: 'Contenido repetido',
        at: '2026-11-16T10:00:00-03:00',
        by: 'Marcos Vidal',
      });
    });

    it('rejects a hidden complaint without its date or reason', () => {
      store.load('12');
      replyData(expectOperation(http, 'AdminComplaintDetail'), detailData({ hidden: true }));
      expect(store.state()).toEqual({ kind: 'error', failure: 'unexpected' });
    });

    it('shows free text as text', () => {
      open({ title: '<img src=x onerror=alert(1)>', description: '<b>negrita</b>' });
      expect(ready().complaint.title).toBe('<img src=x onerror=alert(1)>');
    });

    it.each([
      ['NOT_FOUND', 'not-found'],
      ['FORBIDDEN', 'forbidden'],
    ])('maps %s to %s', (code, failure) => {
      store.load('12');
      replyError(expectOperation(http, 'AdminComplaintDetail'), code);
      expect(store.state()).toEqual({ kind: 'error', failure });
    });

    it('reports a connection failure and can reload', () => {
      store.load('12');
      replyNetworkFailure(expectOperation(http, 'AdminComplaintDetail'));
      expect(store.state()).toEqual({ kind: 'error', failure: 'connection' });
      store.reload();
      replyData(expectOperation(http, 'AdminComplaintDetail'), detailData());
      expect(store.state().kind).toBe('ready');
    });

    it('ignores the answer of a complaint that is no longer shown', () => {
      store.load('1');
      const first = expectOperation(http, 'AdminComplaintDetail');
      store.load('2');
      const second = expectOperation(http, 'AdminComplaintDetail');
      replyData(second, detailData({ id: '2', title: 'Segundo' }));
      expect(first.cancelled).toBe(true);
      expect(ready().complaint.title).toBe('Segundo');
    });
  });

  describe('history', () => {
    it('loads more changes without duplicating the ones already shown', () => {
      open({}, changes(1, 10), { hasNextPage: true, endCursor: 'h10' });
      store.loadMoreHistory();
      const request = expectOperation(http, 'AdminComplaintHistory');
      expect(variablesOf(request)).toEqual({ id: '12', first: 10, after: 'h10' });
      // Positional cursors can repeat an entry already shown.
      replyData(request, historyData([...changes(10, 1), ...changes(11, 4)], { hasNextPage: false, endCursor: 'h14' }));
      expect(ready().history.entries.map((entry) => entry.id)).toEqual(
        Array.from({ length: 14 }, (_, index) => String(index + 1)),
      );
      expect(ready().history.hasMore).toBe(false);
    });

    it('does not load twice at once and keeps what was loaded when a page fails', () => {
      open({}, changes(1, 10), { hasNextPage: true, endCursor: 'h10' });
      store.loadMoreHistory();
      store.loadMoreHistory();
      replyNetworkFailure(expectOperation(http, 'AdminComplaintHistory'));
      expect(ready().history.entries).toHaveLength(10);
      expect(ready().history.loadFailed).toBe(true);
      expect(ready().history.hasMore).toBe(true);
    });

    it('never names the changer of an anonymous complaint in later pages', () => {
      open({ anonymous: true, author: null }, changes(1, 10), { hasNextPage: true, endCursor: 'h10' });
      store.loadMoreHistory();
      replyData(expectOperation(http, 'AdminComplaintHistory'), historyData(changes(11, 1), {}, true));
      expect(ready().history.entries.every((entry) => entry.changedBy === null)).toBe(true);
    });

    it('with more than 50 changes, a status change resets to the first page of 10 and says so', () => {
      open({}, changes(1, 10), { hasNextPage: true, endCursor: 'h10' });
      for (let page = 1; page <= 4; page++) {
        store.loadMoreHistory();
        replyData(
          expectOperation(http, 'AdminComplaintHistory'),
          historyData(changes(page * 10 + 1, 10), { hasNextPage: true, endCursor: `h${(page + 1) * 10}` }),
        );
      }
      store.loadMoreHistory();
      replyData(expectOperation(http, 'AdminComplaintHistory'), historyData(changes(51, 5), { hasNextPage: false, endCursor: 'h55' }));
      expect(ready().history.entries).toHaveLength(55);
      expect(new Set(ready().history.entries.map((entry) => entry.id)).size).toBe(55);

      store.setStatus('IN_REVIEW');
      store.saveStatus();
      replyData(
        expectOperation(http, 'UpdateComplaintStatus'),
        statusPayload({ status: 'IN_REVIEW' }, changeNode('56')),
      );
      // The history is read again from the first page; the old cursors are dropped.
      const refresh = expectOperation(http, 'AdminComplaintDetail');
      expect(variablesOf(refresh)).toEqual({ id: '12', first: 10 });
      replyData(refresh, detailData({ status: 'IN_REVIEW' }, changes(1, 10), { hasNextPage: true, endCursor: 'fresh10' }));
      expect(ready().history.entries).toHaveLength(10);
      expect(ready().history.cursor).toBe('fresh10');
      expect(store.historyNotice()).toContain('primeros 10 cambios');

      store.loadMoreHistory();
      expect(variablesOf(expectOperation(http, 'AdminComplaintHistory'))).toMatchObject({ after: 'fresh10' });
    });

    it('ignores a "load more" answer that arrives after the history was reset', () => {
      open({}, changes(1, 10), { hasNextPage: true, endCursor: 'h10' });
      store.loadMoreHistory();
      const late = expectOperation(http, 'AdminComplaintHistory');
      store.setStatus('RESOLVED');
      store.setNote('Reparación terminada.');
      store.saveStatus();
      replyData(expectOperation(http, 'UpdateComplaintStatus'), statusPayload({ status: 'RESOLVED' }, changeNode('11')));
      replyData(
        expectOperation(http, 'AdminComplaintDetail'),
        detailData({ status: 'RESOLVED' }, changes(1, 10), { hasNextPage: true, endCursor: 'fresh10' }),
      );
      replyData(late, historyData(changes(11, 10), { hasNextPage: false, endCursor: 'old20' }));
      expect(ready().history.entries).toHaveLength(10);
      expect(ready().history.cursor).toBe('fresh10');
    });

    it('marks the history as stale when the refresh fails, without inventing an entry', () => {
      open({}, [], {});
      store.setStatus('IN_REVIEW');
      store.saveStatus();
      replyData(expectOperation(http, 'UpdateComplaintStatus'), statusPayload({ status: 'IN_REVIEW' }, changeNode('1')));
      replyNetworkFailure(expectOperation(http, 'AdminComplaintDetail'));
      expect(ready().complaint.status).toBe('IN_REVIEW');
      expect(ready().history.entries).toEqual([]);
      expect(ready().history.stale).toBe(true);
    });
  });

  describe('changing the status', () => {
    it('sends the trimmed note and confirms only after the server answers', () => {
      open();
      store.setStatus('IN_REVIEW');
      store.setNote('  Inspección programada.  ');
      store.saveStatus();
      const request = expectOperation(http, 'UpdateComplaintStatus');
      expect(variablesOf(request)).toEqual({ complaintId: '12', status: 'IN_REVIEW', note: 'Inspección programada.' });
      expect(store.submitting()).toBe(true);
      expect(store.feedback()).toBeNull();
      expect(ready().complaint.status).toBe('NEW');
      replyData(request, statusPayload({ status: 'IN_REVIEW' }, changeNode('1', { note: 'Inspección programada.' })));
      expect(ready().complaint.status).toBe('IN_REVIEW');
      expect(store.feedback()?.tone).toBe('success');
      expect(store.draft()).toEqual({ status: 'IN_REVIEW', note: '' });
      expect(sync).toEqual(['12']);
      replyData(expectOperation(http, 'AdminComplaintDetail'), detailData({ status: 'IN_REVIEW' }, [changeNode('1')]));
      expect(ready().history.entries).toHaveLength(1);
    });

    it('sends an empty note as null', () => {
      open();
      store.setStatus('IN_PROGRESS');
      store.setNote('   ');
      store.saveStatus();
      expect(variablesOf(expectOperation(http, 'UpdateComplaintStatus'))['note']).toBeNull();
    });

    it('requires a nonblank note for closure and sends it trimmed', () => {
      open();
      store.setStatus('RESOLVED');
      store.setNote('  \n ');
      store.saveStatus();
      expect(store.problems().note).toBe('blank');
      http.expectNone('/graphql');

      store.setNote('  Reparación terminada.  ');
      store.saveStatus();
      const mutation = expectOperation(http, 'UpdateComplaintStatus');
      expect(variablesOf(mutation)).toEqual({ complaintId: '12', status: 'RESOLVED', note: 'Reparación terminada.' });
      const change = changeNode('1', { toStatus: 'RESOLVED', note: 'Reparación terminada.' });
      replyData(mutation, statusPayload({ status: 'RESOLVED' }, change));
      expect(store.draft()).toBeNull();
      expect(store.hasDraft()).toBe(false);
      replyData(expectOperation(http, 'AdminComplaintDetail'), detailData({ status: 'RESOLVED' }, [change]));
      expect(ready().history.entries[0]?.note).toBe('Reparación terminada.');
    });

    it('prevents reopening but still tracks an unsaved hiding reason', () => {
      open({ status: 'RESOLVED' });
      store.setStatus('NEW');
      store.setNote('Reabrir');
      store.saveStatus();
      expect(store.draft()).toBeNull();
      expect(pending(http, 'UpdateComplaintStatus')).toHaveLength(0);
      store.openDialog('hide');
      store.setReason('Motivo de moderación');
      expect(store.hasDraft()).toBe(true);
    });

    it('refreshes the closure history when another administrator already set the same status', () => {
      open();
      store.setStatus('RESOLVED');
      store.setNote('Intento de cierre');
      store.saveStatus();
      replyData(expectOperation(http, 'UpdateComplaintStatus'), statusPayload({ status: 'RESOLVED' }, null));
      expect(store.draft()).toBeNull();
      expect(store.feedback()?.text).toContain('la nota no se guardó');
      const change = changeNode('1', { toStatus: 'RESOLVED', note: 'Cierre original' });
      replyData(expectOperation(http, 'AdminComplaintDetail'), detailData({ status: 'RESOLVED' }, [change]));
      expect(ready().history.entries[0]?.note).toBe('Cierre original');
      expect(sync).toEqual(['12']);
    });

    it('does nothing when the status was not changed', () => {
      open();
      store.saveStatus();
      expect(pending(http, 'UpdateComplaintStatus')).toHaveLength(0);
    });

    it('treats an unchanged server status as idempotent: no history, no invented change', () => {
      open({ status: 'NEW' });
      store.setStatus('IN_REVIEW');
      store.setNote('Otra persona ya lo cambió');
      store.saveStatus();
      replyData(expectOperation(http, 'UpdateComplaintStatus'), statusPayload({ status: 'IN_REVIEW' }, null));
      expect(store.feedback()?.tone).toBe('info');
      expect(store.feedback()?.text).toContain('No se registró ningún cambio');
      expect(pending(http, 'AdminComplaintDetail')).toHaveLength(0);
      expect(ready().history.entries).toEqual([]);
    });

    it('sends only once when submitted twice in a row', () => {
      open();
      store.setStatus('IN_REVIEW');
      store.saveStatus();
      store.saveStatus();
      expect(pending(http, 'UpdateComplaintStatus')).toHaveLength(1);
    });

    it('accepts 500 emoji and rejects 501 characters before sending', () => {
      open();
      store.setStatus('RESOLVED');
      store.setNote('a'.repeat(501));
      store.saveStatus();
      expect(pending(http, 'UpdateComplaintStatus')).toHaveLength(0);
      expect(store.problems().note).toBe('too_long');
      store.setNote('😀'.repeat(500));
      expect(store.problems().note).toBeNull();
      store.saveStatus();
      expect(pending(http, 'UpdateComplaintStatus')).toHaveLength(1);
    });

    it('keeps the draft and shows the field error when the server rejects the note', () => {
      open();
      store.setStatus('IN_REVIEW');
      store.setNote('texto');
      store.saveStatus();
      request(http, 'UpdateComplaintStatus').flush({
        errors: [{ message: 'x', extensions: { code: 'VALIDATION_ERROR', details: { note: ['too_long'] } } }],
        data: null,
      });
      expect(store.problems().note).toBe('too_long');
      expect(store.draft()).toEqual({ status: 'IN_REVIEW', note: 'texto' });
      expect(store.submitting()).toBe(false);
      expect(store.uncertain()).toBeNull();
    });

    it('keeps the draft and says so on an unexpected server error', () => {
      open();
      store.setStatus('IN_REVIEW');
      store.setNote('texto');
      store.saveStatus();
      replyError(expectOperation(http, 'UpdateComplaintStatus'), 'INVALID_VARIABLES', 400);
      expect(store.feedback()?.tone).toBe('error');
      expect(store.draft()).toEqual({ status: 'IN_REVIEW', note: 'texto' });
      expect(store.uncertain()).toBeNull();
    });
  });

  describe('hiding and restoring', () => {
    it('requires a reason and sends nothing without it', () => {
      open();
      store.openDialog('hide');
      store.setReason('   ');
      store.hide();
      expect(pending(http, 'HideComplaint')).toHaveLength(0);
      expect(store.problems().reason).toBe('blank');
      store.setReason('a'.repeat(501));
      store.hide();
      expect(store.problems().reason).toBe('too_long');
      expect(pending(http, 'HideComplaint')).toHaveLength(0);
    });

    it('hides with the trimmed reason and keeps status and history', () => {
      open({ status: 'IN_PROGRESS' }, [changeNode('1')]);
      store.openDialog('hide');
      store.setReason('  Lenguaje ofensivo  ');
      store.hide();
      const request = expectOperation(http, 'HideComplaint');
      expect(variablesOf(request)).toEqual({ complaintId: '12', reason: 'Lenguaje ofensivo' });
      expect(store.dialog()).toBe('hide');
      replyData(request, hidePayload({ status: 'IN_PROGRESS', ...hiddenFields({ hiddenReason: 'Lenguaje ofensivo' }) }));
      expect(store.dialog()).toBeNull();
      expect(ready().complaint.hiding?.reason).toBe('Lenguaje ofensivo');
      expect(ready().complaint.status).toBe('IN_PROGRESS');
      expect(ready().history.entries).toHaveLength(1);
      expect(store.feedback()?.text).toContain('sigue disponible aquí');
      expect(pending(http, 'AdminComplaintDetail')).toHaveLength(0);
      expect(sync).toEqual(['12']);
    });

    it('reports an already hidden complaint as idempotent and keeps the original reason', () => {
      open();
      store.openDialog('hide');
      store.setReason('Mi motivo');
      store.hide();
      replyData(expectOperation(http, 'HideComplaint'), hidePayload(hiddenFields({ hiddenReason: 'Motivo original' })));
      expect(ready().complaint.hiding?.reason).toBe('Motivo original');
      expect(store.feedback()?.tone).toBe('info');
    });

    it('keeps the dialog and the reason when hiding fails', () => {
      open();
      store.openDialog('hide');
      store.setReason('Motivo');
      store.hide();
      replyError(expectOperation(http, 'HideComplaint'), 'UNKNOWN');
      expect(store.dialog()).toBe('hide');
      expect(store.reason()).toBe('Motivo');
      expect(store.feedback()?.tone).toBe('error');
    });

    it('closes the dialog and discards the reason on cancel', () => {
      open();
      store.openDialog('hide');
      store.setReason('Motivo');
      store.cancelDialog();
      expect(store.dialog()).toBeNull();
      expect(store.reason()).toBe('');
    });

    it('restores a hidden complaint, keeping status and history', () => {
      open({ status: 'RESOLVED', ...hiddenFields() }, [changeNode('1')]);
      store.openDialog('restore');
      store.restore();
      expect(variablesOf(expectOperation(http, 'RestoreComplaint'))).toEqual({ complaintId: '12' });
    });

    it('shows the complaint as visible again after a restore', () => {
      open(hiddenFields());
      store.openDialog('restore');
      store.restore();
      replyData(expectOperation(http, 'RestoreComplaint'), restorePayload({}));
      expect(ready().complaint.hiding).toBeNull();
      expect(store.dialog()).toBeNull();
      expect(store.feedback()?.text).toContain('disponible para los residentes');
      expect(sync).toEqual(['12']);
    });
  });

  describe('resolving reports', () => {
    function openReports(): void {
      open({ hasPendingReports: true, reports: reportPage([reportNode('30'), reportNode('31')], 'r2') });
    }

    function resolve(reportId: string, decision: 'DISMISS' | 'UPHOLD_AND_HIDE'): TestRequest {
      expect(store.openReportConfirmation(reportId, decision)).toBe(true);
      store.resolveReport();
      return expectOperation(http, 'ResolveComplaintReport');
    }

    it('upholds one report, uses the server visibility and pending flag, and keeps independent state', () => {
      openReports();
      store.setStatus('IN_REVIEW');
      store.setNote('mi nota');
      store.resolveReport();
      expect(pending(http, 'ResolveComplaintReport')).toHaveLength(0);
      const request = resolve('31', 'UPHOLD_AND_HIDE');
      store.saveStatus();
      store.resolveReport();
      expect(pending(http, 'UpdateComplaintStatus')).toHaveLength(0);
      expect(pending(http, 'ResolveComplaintReport')).toHaveLength(0);
      expect(ready().complaint.hiding).toBeNull();
      replyData(request, resolvePayload(
        { hasPendingReports: true, ...hiddenFields({ hiddenReason: 'Motivo original' }) },
        reportNode('31', { status: 'UPHELD', resolvedAt: '2026-11-16T10:00:00-03:00' }),
      ));
      expect(ready().reports.entries.map(({ status }) => status)).toEqual(['PENDING', 'UPHELD']);
      expect(ready().reports.endCursor).toBe('r2');
      expect(ready().complaint.hiding?.reason).toBe('Motivo original');
      expect(ready().complaint.hasPendingReports).toBe(true);
      expect(store.draft()).toEqual({ status: 'IN_REVIEW', note: 'mi nota' });
      expect(store.openReportConfirmation('31', 'DISMISS')).toBe(false);
      expect(sync).toEqual(['12']);
    });

    it('checks the specific report on a later page after a failed write, without retrying the mutation', () => {
      openReports();
      store.loadMoreReports();
      store.loadMoreReports();
      const more = expectOperation(http, 'AdminComplaintReports');
      expect(variablesOf(more)).toEqual({ id: '12', first: 10, after: 'r2' });
      expect(pending(http, 'AdminComplaintReports')).toHaveLength(0);
      replyData(more, { adminComplaint: { reports: reportPage([reportNode('31'), reportNode('32')]) } });
      expect(ready().reports.entries.map(({ id }) => id)).toEqual(['30', '31', '32']);
      const request = resolve('32', 'DISMISS');
      request.flush('upstream error', { status: 503, statusText: 'Service Unavailable' });
      expect(store.openReportConfirmation('31', 'DISMISS')).toBe(false);
      expect(pending(http, 'AdminComplaintDetail')).toHaveLength(0);
      store.checkCurrentState();
      const freshDetail = { hasPendingReports: true, reports: reportPage([reportNode('30'), reportNode('31')], 'fresh') };
      replyData(expectOperation(http, 'AdminComplaintDetail'), detailData(freshDetail));
      replyNetworkFailure(expectOperation(http, 'AdminComplaintReports'));
      expect(store.uncertain()?.checkFailed).toBe(true);
      expect(store.blocked()).toBe(true);
      store.checkCurrentState();
      replyData(expectOperation(http, 'AdminComplaintDetail'), detailData(freshDetail));
      const next = expectOperation(http, 'AdminComplaintReports');
      expect(variablesOf(next)['after']).toBe('fresh');
      replyData(next, { adminComplaint: { reports: reportPage([reportNode('32', { status: 'DISMISSED' })]) } });
      expect(store.feedback()?.text).toContain('Estado actual de la denuncia: Descartada');
      expect(store.blocked()).toBe(false);
      expect(ready().reports.entries.map(({ status }) => status)).toEqual(['PENDING', 'PENDING', 'DISMISSED']);
      expect(sync).toEqual(['12']);
      expect(pending(http, 'ResolveComplaintReport')).toHaveLength(0);
    });

    it('does not overwrite newer report and visibility fields with an overlapping history refresh', () => {
      openReports();
      store.refreshHistory();
      const refresh = expectOperation(http, 'AdminComplaintDetail');
      const resolution = resolve('30', 'UPHOLD_AND_HIDE');
      replyData(resolution, resolvePayload({ hasPendingReports: true, ...hiddenFields() }, reportNode('30', { status: 'UPHELD' })));
      replyData(refresh, detailData({ hasPendingReports: true, reports: reportPage([reportNode('30')]) }, [changeNode('1')]));
      expect(ready().complaint.hiding).not.toBeNull();
      expect(ready().reports.entries[0]?.status).toBe('UPHELD');
      expect(ready().history.entries).toHaveLength(1);
    });

    it('refreshes detail and list on an already resolved conflict without attempting a second write', () => {
      openReports();
      // Exercise the store with the normalized error supplied by the shared GraphQL client.
      const conflict = new GraphqlOperationError('REPORT_ALREADY_RESOLVED', 'irrelevant');
      const mutation = vi.spyOn(TestBed.inject(ManagementApi), 'resolveReport').mockReturnValueOnce(throwError(() => conflict));
      expect(store.openReportConfirmation('30', 'UPHOLD_AND_HIDE')).toBe(true);
      store.resolveReport();
      expect(store.uncertain()?.conflict).toBe('report-resolved');
      expect(store.blocked()).toBe(true);
      replyData(expectOperation(http, 'AdminComplaintDetail'), detailData({
        hasPendingReports: true,
        reports: reportPage([reportNode('30', { status: 'DISMISSED' }), reportNode('31')]),
      }));
      expect(store.feedback()?.text).toContain('La denuncia ya había sido resuelta. Estado actual de la denuncia: Descartada.');
      expect(ready().complaint.hiding).toBeNull();
      expect(store.openReportConfirmation('30', 'UPHOLD_AND_HIDE')).toBe(false);
      expect(sync).toEqual(['12']);
      expect(mutation).toHaveBeenCalledTimes(1);
    });

    it('refreshes the list but does not attach a late resolution to another complaint', () => {
      openReports();
      const request = resolve('30', 'DISMISS');
      open({ id: '13', reports: reportPage([reportNode('40')]) });
      replyData(request, resolvePayload({ hasPendingReports: true }, reportNode('30', { status: 'DISMISSED' })));
      expect(ready().complaint.id).toBe('13');
      expect(ready().reports.entries.map(({ id }) => id)).toEqual(['40']);
      expect(store.feedback()).toBeNull();
      expect(sync).toEqual(['12']);
    });
  });

  describe('failures of a mutation', () => {
    it('retries only the detail read after a concurrent closure and refreshes the list', () => {
      open();
      store.setStatus('IN_PROGRESS');
      store.setNote('Cambio pendiente');
      store.saveStatus();
      replyError(expectOperation(http, 'UpdateComplaintStatus'), 'COMPLAINT_RESOLVED');
      expect(store.draft()).toBeNull();
      expect(store.uncertain()?.conflict).toBe('complaint-resolved');
      replyNetworkFailure(expectOperation(http, 'AdminComplaintDetail'));
      expect(store.uncertain()?.checkFailed).toBe(true);
      expect(store.blocked()).toBe(true);

      store.checkCurrentState();
      const change = changeNode('1', { toStatus: 'RESOLVED', note: 'Cierre registrado' });
      replyData(expectOperation(http, 'AdminComplaintDetail'), detailData({ status: 'RESOLVED' }, [change]));
      expect(ready().complaint.status).toBe('RESOLVED');
      expect(ready().history.entries[0]?.note).toBe('Cierre registrado');
      expect(store.feedback()?.text).toContain('No se aplicó el cambio');
      expect(store.blocked()).toBe(false);
      expect(sync).toEqual(['12']);
      store.saveStatus();
      expect(pending(http, 'UpdateComplaintStatus')).toHaveLength(0);
    });

    it('after a network failure the result is uncertain: no retry, no new submissions', () => {
      open();
      store.setStatus('IN_REVIEW');
      store.setNote('mi nota');
      store.saveStatus();
      replyNetworkFailure(expectOperation(http, 'UpdateComplaintStatus'));
      expect(store.uncertain()).toEqual({ action: 'status', checking: false, checkFailed: false });
      expect(store.blocked()).toBe(true);
      expect(store.feedback()).toBeNull();
      store.saveStatus();
      store.openDialog('hide');
      expect(store.dialog()).toBeNull();
      // Nothing was sent automatically or on demand.
      expect(pending(http, 'UpdateComplaintStatus')).toHaveLength(0);
      expect(store.draft()).toEqual({ status: 'IN_REVIEW', note: 'mi nota' });
    });

    it('treats a 5xx answer and an unreadable body as uncertain too', () => {
      open();
      store.setStatus('IN_REVIEW');
      store.saveStatus();
      request(http, 'UpdateComplaintStatus').flush('oops', { status: 502, statusText: 'Bad Gateway' });
      expect(store.uncertain()?.action).toBe('status');
    });

    it('checks the current state before allowing a new submission, keeping the draft', () => {
      open();
      store.setStatus('IN_REVIEW');
      store.setNote('mi nota');
      store.saveStatus();
      replyNetworkFailure(expectOperation(http, 'UpdateComplaintStatus'));
      store.checkCurrentState();
      expect(store.uncertain()?.checking).toBe(true);
      const check = expectOperation(http, 'AdminComplaintDetail');
      replyData(check, detailData({ status: 'IN_REVIEW' }, [changeNode('1')]));
      expect(store.uncertain()).toBeNull();
      expect(ready().complaint.status).toBe('IN_REVIEW');
      expect(store.feedback()?.text).toContain('No podemos saber si lo aplicó el envío anterior');
      expect(store.draft()).toEqual({ status: 'IN_REVIEW', note: 'mi nota' });
      expect(store.blocked()).toBe(false);
    });

    it('does not claim the previous attempt was applied or lost when the check differs', () => {
      open();
      store.setStatus('IN_REVIEW');
      store.saveStatus();
      replyNetworkFailure(expectOperation(http, 'UpdateComplaintStatus'));
      store.checkCurrentState();
      replyData(expectOperation(http, 'AdminComplaintDetail'), detailData({ status: 'NEW' }));
      expect(store.feedback()?.text).toContain('no aparece reflejado');
      expect(store.feedback()?.text).toContain('podría reflejarse más tarde');
    });

    it('stays blocked when the check itself fails', () => {
      open();
      store.openDialog('hide');
      store.setReason('Motivo');
      store.hide();
      replyNetworkFailure(expectOperation(http, 'HideComplaint'));
      store.checkCurrentState();
      replyNetworkFailure(expectOperation(http, 'AdminComplaintDetail'));
      expect(store.uncertain()).toEqual({ action: 'hide', checking: false, checkFailed: true });
      expect(store.blocked()).toBe(true);
      expect(store.reason()).toBe('Motivo');
    });

    it('turns FORBIDDEN into a permission state that disables the controls', () => {
      open();
      store.setStatus('IN_REVIEW');
      store.saveStatus();
      replyError(expectOperation(http, 'UpdateComplaintStatus'), 'FORBIDDEN');
      expect(store.forbidden()).toBe(true);
      expect(store.blocked()).toBe(true);
    });

    it('turns NOT_FOUND into a not-found state', () => {
      open();
      store.openDialog('restore');
      store.restore();
      replyError(expectOperation(http, 'RestoreComplaint'), 'NOT_FOUND');
      expect(store.state()).toEqual({ kind: 'error', failure: 'not-found' });
      expect(store.dialog()).toBeNull();
    });

    it('UNAUTHENTICATED ends only the current session and shows nothing on the screen', () => {
      const identity = TestBed.inject(SessionIdentity);
      let expired = 0;
      identity.expired$.subscribe(() => expired++);
      open();
      store.setStatus('IN_REVIEW');
      store.saveStatus();
      replyError(expectOperation(http, 'UpdateComplaintStatus'), 'UNAUTHENTICATED');
      expect(expired).toBe(1);
      expect(identity.snapshot().token).toBeNull();
      expect(store.feedback()).toBeNull();
      expect(store.uncertain()).toBeNull();
      expect(ready().complaint.status).toBe('NEW');
    });

    it('drops the answer of a session that was replaced while the request was in flight', () => {
      const identity = TestBed.inject(SessionIdentity);
      open();
      store.setStatus('IN_REVIEW');
      store.saveStatus();
      const inFlight = expectOperation(http, 'UpdateComplaintStatus');
      identity.establish('token-b');
      replyData(inFlight, statusPayload({ status: 'IN_REVIEW' }, changeNode('1')));
      expect(ready().complaint.status).toBe('NEW');
      expect(store.feedback()).toBeNull();
      expect(sync).toEqual([]);
    });
  });

  describe('one complaint at a time', () => {
    it('a late answer for another complaint does not touch the one on screen, but refreshes the list', () => {
      open({ id: '1', title: 'Uno' });
      store.setStatus('IN_REVIEW');
      store.saveStatus();
      const mutation = expectOperation(http, 'UpdateComplaintStatus');
      store.load('2');
      replyData(expectOperation(http, 'AdminComplaintDetail'), detailData({ id: '2', title: 'Dos' }));
      replyData(mutation, statusPayload({ id: '1', title: 'Uno', status: 'IN_REVIEW' }, changeNode('1')));
      expect(ready().complaint.title).toBe('Dos');
      expect(ready().complaint.status).toBe('NEW');
      expect(store.feedback()).toBeNull();
      expect(pending(http, 'AdminComplaintDetail')).toHaveLength(0);
      expect(sync).toEqual(['1']);
    });

    it('does not carry drafts, dialogs or messages to the next complaint', () => {
      open({ id: '1' });
      store.setStatus('RESOLVED');
      store.setNote('nota');
      store.openDialog('hide');
      store.setReason('motivo');
      store.load('2');
      replyData(expectOperation(http, 'AdminComplaintDetail'), detailData({ id: '2' }));
      expect(store.draft()).toEqual({ status: 'NEW', note: '' });
      expect(store.dialog()).toBeNull();
      expect(store.reason()).toBe('');
      expect(store.hasDraft()).toBe(false);
    });

    it('lets a second complaint be submitted while the first is still pending', () => {
      open({ id: '1' });
      store.setStatus('IN_REVIEW');
      store.saveStatus();
      expectOperation(http, 'UpdateComplaintStatus');
      store.load('2');
      replyData(expectOperation(http, 'AdminComplaintDetail'), detailData({ id: '2' }));
      expect(store.submitting()).toBe(false);
      store.setStatus('RESOLVED');
      store.setNote('Reparación terminada.');
      store.saveStatus();
      expect(variablesOf(expectOperation(http, 'UpdateComplaintStatus'))).toMatchObject({ complaintId: '2' });
    });
  });

  describe('unsaved work', () => {
    it('is a draft when another status, a note or a reason is typed', () => {
      const work = TestBed.inject(UnsavedWork);
      open();
      expect(work.needsConfirmation()).toBe(false);
      store.setStatus('IN_REVIEW');
      expect(work.needsConfirmation()).toBe(true);
      store.setStatus('NEW');
      expect(work.needsConfirmation()).toBe(false);
      store.setNote('algo');
      expect(work.needsConfirmation()).toBe(true);
      store.setNote('');
      store.openDialog('hide');
      store.setReason('motivo');
      expect(work.needsConfirmation()).toBe(true);
    });

    it('is pending while a submission is in flight', () => {
      const work = TestBed.inject(UnsavedWork);
      open();
      store.setStatus('IN_REVIEW');
      store.saveStatus();
      expectOperation(http, 'UpdateComplaintStatus');
      expect(store.isPending()).toBe(true);
      expect(work.needsConfirmation()).toBe(true);
    });

    it('detaches when the store is destroyed', () => {
      const work = TestBed.inject(UnsavedWork);
      open();
      store.setNote('algo');
      store.ngOnDestroy();
      expect(work.needsConfirmation()).toBe(false);
    });
  });
});

function request(http: HttpTestingController, operation: string): TestRequest {
  return expectOperation(http, operation);
}
