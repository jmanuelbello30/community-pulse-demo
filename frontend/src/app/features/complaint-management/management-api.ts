import { Injectable, inject } from '@angular/core';
import { Observable } from 'rxjs';
import {
  Decoder,
  ResponseShapeError,
  nullable,
  prop,
  readArray,
  readBoolean,
  readInt,
  readIsoDateTime,
  readObject,
  readString,
} from '../../core/graphql/decode';
import { GraphqlClient, GraphqlOperation } from '../../core/graphql/graphql-client';
import {
  CATEGORY_FIELDS,
  CategoryRef,
  ComplaintStatus,
  decodeCategory,
  decodeStatus,
} from '../../shared/model/complaint-types';
import { ListQuery } from './management-query';

export const LIST_PAGE_SIZE = 20;
export const HISTORY_PAGE_SIZE = 10;
export const REPORTS_PAGE_SIZE = 10;

export interface PageInfo {
  readonly hasNextPage: boolean;
  readonly hasPreviousPage: boolean;
  readonly startCursor: string | null;
  readonly endCursor: string | null;
}

/** What a list card needs: no description and no author. */
export interface ComplaintListItem {
  readonly id: string;
  readonly title: string;
  readonly status: ComplaintStatus;
  readonly anonymous: boolean;
  readonly supportsCount: number;
  readonly createdAt: string;
  readonly hidden: boolean;
  readonly hasPendingReports: boolean;
  readonly category: CategoryRef;
}

export interface ComplaintPage {
  readonly items: readonly ComplaintListItem[];
  readonly pageInfo: PageInfo;
}

export interface ComplaintAuthor {
  readonly name: string;
  readonly unit: string | null;
}

/** The current hiding of a complaint. `by` is null for anonymous complaints. */
export interface Hiding {
  readonly reason: string;
  readonly at: string;
  readonly by: string | null;
}

export interface ManagedComplaint {
  readonly id: string;
  readonly title: string;
  readonly description: string;
  readonly status: ComplaintStatus;
  readonly anonymous: boolean;
  readonly supportsCount: number;
  readonly createdAt: string;
  readonly category: CategoryRef;
  readonly author: ComplaintAuthor | null;
  readonly hiding: Hiding | null;
  readonly hasPendingReports: boolean;
}

export interface StatusChange {
  readonly id: string;
  readonly fromStatus: ComplaintStatus;
  readonly toStatus: ComplaintStatus;
  readonly note: string | null;
  readonly createdAt: string;
  readonly changedBy: string | null;
}

export interface HistoryPage {
  readonly entries: readonly StatusChange[];
  readonly hasNextPage: boolean;
  readonly endCursor: string | null;
}

export interface ManagedDetail {
  readonly complaint: ManagedComplaint;
  readonly history: HistoryPage;
  readonly reports: ReportsPage;
}

export const REPORT_REASON_LABELS = {
  INAPPROPRIATE_LANGUAGE: 'Lenguaje inapropiado',
  MISUSE: 'Uso indebido',
};

export const REPORT_STATUS_LABELS = {
  PENDING: 'Pendiente',
  DISMISSED: 'Descartada',
  UPHELD: 'Confirmada',
};

export type ReportDecision = 'DISMISS' | 'UPHOLD_AND_HIDE';

export interface ComplaintReport {
  readonly id: string;
  readonly reason: keyof typeof REPORT_REASON_LABELS;
  readonly status: keyof typeof REPORT_STATUS_LABELS;
  readonly createdAt: string;
  readonly resolvedAt: string | null;
}

export interface ReportsPage {
  readonly entries: readonly ComplaintReport[];
  readonly hasNextPage: boolean;
  readonly endCursor: string | null;
}

interface ReportResolution {
  readonly complaint: ManagedComplaint;
  readonly report: ComplaintReport;
}

export interface StatusUpdate {
  readonly complaint: ManagedComplaint;
  /** Null when the complaint already had that status (nothing was recorded). */
  readonly change: StatusChange | null;
}

// ---- GraphQL documents ----

const COMPLAINT_FIELDS = `id title description status anonymous supportsCount createdAt
    category { ${CATEGORY_FIELDS} }
    author { name unit }
    hidden hiddenAt hiddenReason hiddenBy { name } hasPendingReports`;

const CHANGE_FIELDS = 'id fromStatus toStatus note createdAt changedBy { name }';
const HISTORY_FIELDS = `nodes { ${CHANGE_FIELDS} } pageInfo { hasNextPage endCursor }`;
const REPORT_FIELDS = 'id reason status createdAt resolvedAt';
const REPORTS_FIELDS = `nodes { ${REPORT_FIELDS} } pageInfo { hasNextPage endCursor }`;

const CATEGORIES: GraphqlOperation = {
  name: 'ManagementCategories',
  query: `query ManagementCategories { categories { ${CATEGORY_FIELDS} } }`,
};

const LIST: GraphqlOperation = {
  name: 'AdminComplaints',
  query: `query AdminComplaints($categoryId: ID, $status: ComplaintStatus, $visibility: ComplaintVisibility,
    $hasPendingReports: Boolean, $first: Int, $after: String, $last: Int, $before: String) {
  adminComplaints(categoryId: $categoryId, status: $status, visibility: $visibility,
       hasPendingReports: $hasPendingReports, first: $first, after: $after, last: $last, before: $before) {
    nodes { id title status anonymous supportsCount createdAt hidden hasPendingReports category { ${CATEGORY_FIELDS} } }
    pageInfo { hasNextPage hasPreviousPage startCursor endCursor }
  }
}`,
};

const DETAIL: GraphqlOperation = {
  name: 'AdminComplaintDetail',
  query: `query AdminComplaintDetail($id: ID!, $first: Int!) {
  adminComplaint(id: $id) {
    ${COMPLAINT_FIELDS}
    statusHistory(first: $first) { ${HISTORY_FIELDS} }
    reports(first: ${REPORTS_PAGE_SIZE}) { ${REPORTS_FIELDS} }
  }
}`,
};

const HISTORY_MORE: GraphqlOperation = {
  name: 'AdminComplaintHistory',
  query: `query AdminComplaintHistory($id: ID!, $first: Int!, $after: String!) {
  adminComplaint(id: $id) {
    anonymous
    statusHistory(first: $first, after: $after) { ${HISTORY_FIELDS} }
  }
}`,
};

const REPORTS_MORE: GraphqlOperation = {
  name: 'AdminComplaintReports',
  query: `query AdminComplaintReports($id: ID!, $first: Int!, $after: String!) {
  adminComplaint(id: $id) { reports(first: $first, after: $after) { ${REPORTS_FIELDS} } }
}`,
};

const RESOLVE_REPORT: GraphqlOperation = {
  name: 'ResolveComplaintReport',
  query: `mutation ResolveComplaintReport($reportId: ID!, $decision: ComplaintReportDecision!) {
  resolveComplaintReport(reportId: $reportId, decision: $decision) {
    complaint { ${COMPLAINT_FIELDS} }
    report { ${REPORT_FIELDS} }
  }
}`,
};

const UPDATE_STATUS: GraphqlOperation = {
  name: 'UpdateComplaintStatus',
  query: `mutation UpdateComplaintStatus($complaintId: ID!, $status: ComplaintStatus!, $note: String) {
  updateComplaintStatus(complaintId: $complaintId, status: $status, note: $note) {
    complaint { ${COMPLAINT_FIELDS} }
    statusChange { ${CHANGE_FIELDS} }
  }
}`,
};

const HIDE: GraphqlOperation = {
  name: 'HideComplaint',
  query: `mutation HideComplaint($complaintId: ID!, $reason: String!) {
  hideComplaint(complaintId: $complaintId, reason: $reason) { complaint { ${COMPLAINT_FIELDS} } }
}`,
};

const RESTORE: GraphqlOperation = {
  name: 'RestoreComplaint',
  query: `mutation RestoreComplaint($complaintId: ID!) {
  restoreComplaint(complaintId: $complaintId) { complaint { ${COMPLAINT_FIELDS} } }
}`,
};

// ---- Decoders ----

function decodePageInfo(value: unknown, path: string): PageInfo {
  const info = readObject(value, path);
  return {
    hasNextPage: prop(info, 'hasNextPage', path, readBoolean),
    hasPreviousPage: prop(info, 'hasPreviousPage', path, readBoolean),
    startCursor: prop(info, 'startCursor', path, nullable(readString)),
    endCursor: prop(info, 'endCursor', path, nullable(readString)),
  };
}

function decodeListItem(value: unknown, path: string): ComplaintListItem {
  const item = readObject(value, path);
  return {
    id: prop(item, 'id', path, readString),
    title: prop(item, 'title', path, readString),
    status: prop(item, 'status', path, decodeStatus),
    anonymous: prop(item, 'anonymous', path, readBoolean),
    supportsCount: prop(item, 'supportsCount', path, readInt),
    createdAt: prop(item, 'createdAt', path, readIsoDateTime),
    hidden: prop(item, 'hidden', path, readBoolean),
    hasPendingReports: prop(item, 'hasPendingReports', path, readBoolean),
    category: prop(item, 'category', path, decodeCategory),
  };
}

function decodeAuthor(value: unknown, path: string): ComplaintAuthor {
  const author = readObject(value, path);
  return {
    name: prop(author, 'name', path, readString),
    unit: prop(author, 'unit', path, nullable(readString)),
  };
}

function decodeActorName(value: unknown, path: string): string {
  return prop(readObject(value, path), 'name', path, readString);
}

function decodeComplaintFields(value: unknown, path: string): ManagedComplaint {
  const complaint = readObject(value, path);
  const anonymous = prop(complaint, 'anonymous', path, readBoolean);
  const author = prop(complaint, 'author', path, nullable(decodeAuthor));
  const hidden = prop(complaint, 'hidden', path, readBoolean);
  const hiddenAt = prop(complaint, 'hiddenAt', path, nullable(readIsoDateTime));
  const hiddenReason = prop(complaint, 'hiddenReason', path, nullable(readString));
  const hiddenBy = prop(complaint, 'hiddenBy', path, nullable(decodeActorName));

  let hiding: Hiding | null = null;
  if (hidden) {
    if (hiddenAt === null || hiddenReason === null) {
      throw new ResponseShapeError(`${path}.hiddenAt`, 'a date and a reason for a hidden complaint');
    }
    // Defense in depth: nobody is named on an anonymous complaint, whatever arrives.
    hiding = { reason: hiddenReason, at: hiddenAt, by: anonymous ? null : hiddenBy };
  }

  return {
    id: prop(complaint, 'id', path, readString),
    title: prop(complaint, 'title', path, readString),
    description: prop(complaint, 'description', path, readString),
    status: prop(complaint, 'status', path, decodeStatus),
    anonymous,
    supportsCount: prop(complaint, 'supportsCount', path, readInt),
    createdAt: prop(complaint, 'createdAt', path, readIsoDateTime),
    category: prop(complaint, 'category', path, decodeCategory),
    author: anonymous ? null : author,
    hiding,
    hasPendingReports: prop(complaint, 'hasPendingReports', path, readBoolean),
  };
}

function decodeChange(anonymous: boolean): Decoder<StatusChange> {
  return (value, path) => {
    const change = readObject(value, path);
    const changedBy = prop(change, 'changedBy', path, nullable(decodeActorName));
    return {
      id: prop(change, 'id', path, readString),
      fromStatus: prop(change, 'fromStatus', path, decodeStatus),
      toStatus: prop(change, 'toStatus', path, decodeStatus),
      note: prop(change, 'note', path, nullable(readString)),
      createdAt: prop(change, 'createdAt', path, readIsoDateTime),
      changedBy: anonymous ? null : changedBy,
    };
  };
}

function decodeHistory(anonymous: boolean): Decoder<HistoryPage> {
  return (value, path) => {
    const connection = readObject(value, path);
    const info = prop(connection, 'pageInfo', path, readObject);
    return {
      entries: prop(connection, 'nodes', path, (nodes, at) => readArray(nodes, at, decodeChange(anonymous))),
      hasNextPage: prop(info, 'hasNextPage', `${path}.pageInfo`, readBoolean),
      endCursor: prop(info, 'endCursor', `${path}.pageInfo`, nullable(readString)),
    };
  };
}

function field(data: unknown, path: string, key: string): Record<string, unknown> {
  return readObject(readObject(data, path)[key], `${path}.${key}`);
}

function decodeReport(value: unknown, path: string): ComplaintReport {
  const report = readObject(value, path);
  const reason = report['reason'];
  const status = report['status'];
  if (reason !== 'INAPPROPRIATE_LANGUAGE' && reason !== 'MISUSE') {
    throw new ResponseShapeError(`${path}.reason`, 'a report reason');
  }
  if (status !== 'PENDING' && status !== 'DISMISSED' && status !== 'UPHELD') {
    throw new ResponseShapeError(`${path}.status`, 'a report status');
  }
  return {
    id: prop(report, 'id', path, readString), reason, status,
    createdAt: prop(report, 'createdAt', path, readIsoDateTime),
    resolvedAt: prop(report, 'resolvedAt', path, nullable(readIsoDateTime)),
  };
}

function decodeReports(value: unknown, path: string): ReportsPage {
  const connection = readObject(value, path);
  const info = prop(connection, 'pageInfo', path, readObject);
  const hasNextPage = prop(info, 'hasNextPage', `${path}.pageInfo`, readBoolean);
  const endCursor = prop(info, 'endCursor', `${path}.pageInfo`, nullable(readString));
  if (hasNextPage && endCursor === null) {
    throw new ResponseShapeError(`${path}.pageInfo.endCursor`, 'a cursor for the next reports page');
  }
  return {
    entries: prop(connection, 'nodes', path, (nodes, at) => readArray(nodes, at, decodeReport)),
    hasNextPage, endCursor,
  };
}

export function decodeCategories(data: unknown, path: string): CategoryRef[] {
  return prop(readObject(data, path), 'categories', path, (value, at) => readArray(value, at, decodeCategory));
}

export function decodeComplaintPage(data: unknown, path: string): ComplaintPage {
  const at = `${path}.adminComplaints`;
  const connection = field(data, path, 'adminComplaints');
  return {
    items: prop(connection, 'nodes', at, (nodes, nodesPath) => readArray(nodes, nodesPath, decodeListItem)),
    pageInfo: prop(connection, 'pageInfo', at, decodePageInfo),
  };
}

export function decodeDetail(data: unknown, path: string): ManagedDetail {
  const at = `${path}.adminComplaint`;
  const raw = field(data, path, 'adminComplaint');
  const complaint = decodeComplaintFields(raw, at);
  return {
    complaint,
    history: prop(raw, 'statusHistory', at, decodeHistory(complaint.anonymous)),
    reports: prop(raw, 'reports', at, decodeReports),
  };
}

export function decodeHistoryMore(data: unknown, path: string): HistoryPage {
  const at = `${path}.adminComplaint`;
  const raw = field(data, path, 'adminComplaint');
  const anonymous = prop(raw, 'anonymous', at, readBoolean);
  return prop(raw, 'statusHistory', at, decodeHistory(anonymous));
}

export function decodeStatusUpdate(data: unknown, path: string): StatusUpdate {
  const at = `${path}.updateComplaintStatus`;
  const payload = field(data, path, 'updateComplaintStatus');
  const complaint = prop(payload, 'complaint', at, decodeComplaintFields);
  return {
    complaint,
    change: prop(payload, 'statusChange', at, nullable(decodeChange(complaint.anonymous))),
  };
}

function decodeMutationComplaint(mutation: string): Decoder<ManagedComplaint> {
  return (data, path) => {
    const at = `${path}.${mutation}`;
    return prop(field(data, path, mutation), 'complaint', at, decodeComplaintFields);
  };
}

function listVariables(query: ListQuery): Record<string, unknown> {
  const base = {
    categoryId: query.category ?? undefined,
    status: query.status ?? undefined,
    visibility: query.visibility.toUpperCase(),
    ...(query.pendingReports ? { hasPendingReports: true } : {}),
  };
  switch (query.page.kind) {
    case 'first':
      return { ...base, first: LIST_PAGE_SIZE };
    case 'after':
      return { ...base, first: LIST_PAGE_SIZE, after: query.page.cursor };
    case 'before':
      return { ...base, last: LIST_PAGE_SIZE, before: query.page.cursor };
  }
}

/** Every operation of the management screen. Nothing here retries: mutations must not. */
@Injectable({ providedIn: 'root' })
export class ManagementApi {
  private readonly client = inject(GraphqlClient);

  categories(): Observable<CategoryRef[]> {
    return this.client.execute(CATEGORIES, {}, decodeCategories);
  }

  list(query: ListQuery): Observable<ComplaintPage> {
    return this.client.execute(LIST, listVariables(query), decodeComplaintPage);
  }

  detail(id: string): Observable<ManagedDetail> {
    return this.client.execute(DETAIL, { id, first: HISTORY_PAGE_SIZE }, decodeDetail);
  }

  historyAfter(id: string, cursor: string): Observable<HistoryPage> {
    return this.client.execute(HISTORY_MORE, { id, first: HISTORY_PAGE_SIZE, after: cursor }, decodeHistoryMore);
  }

  reportsAfter(id: string, cursor: string): Observable<ReportsPage> {
    return this.client.execute(REPORTS_MORE, { id, first: REPORTS_PAGE_SIZE, after: cursor }, (data, path) =>
      prop(field(data, path, 'adminComplaint'), 'reports', `${path}.adminComplaint`, decodeReports),
    );
  }

  resolveReport(id: string, reportId: string, decision: ReportDecision): Observable<ReportResolution> {
    return this.client.execute(RESOLVE_REPORT, { reportId, decision }, (data, path) => {
      const at = `${path}.resolveComplaintReport`;
      const payload = field(data, path, 'resolveComplaintReport');
      const complaint = prop(payload, 'complaint', at, decodeComplaintFields);
      const report = prop(payload, 'report', at, decodeReport);
      if (complaint.id !== id || report.id !== reportId ||
          report.status !== (decision === 'DISMISS' ? 'DISMISSED' : 'UPHELD') ||
          (decision === 'UPHOLD_AND_HIDE' && complaint.hiding === null)) {
        throw new ResponseShapeError(at, 'the requested report resolution');
      }
      return { complaint, report };
    });
  }

  updateStatus(id: string, status: ComplaintStatus, note: string | null): Observable<StatusUpdate> {
    return this.client.execute(UPDATE_STATUS, { complaintId: id, status, note }, decodeStatusUpdate);
  }

  hide(id: string, reason: string): Observable<ManagedComplaint> {
    return this.client.execute(HIDE, { complaintId: id, reason }, decodeMutationComplaint('hideComplaint'));
  }

  restore(id: string): Observable<ManagedComplaint> {
    return this.client.execute(RESTORE, { complaintId: id }, decodeMutationComplaint('restoreComplaint'));
  }
}
