import {
  complaintFields as baseComplaintFields,
  detailData as baseDetailData,
  listNode as baseListNode,
} from '../../../testing/management-fixtures';

export { category, changeNode, hiddenFields, historyData, listData } from '../../../testing/management-fixtures';

export function listNode(id: string, overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return baseListNode(id, { hasPendingReports: false, ...overrides });
}

export function complaintFields(overrides: Record<string, unknown>): Record<string, unknown> {
  return baseComplaintFields({ hasPendingReports: false, ...overrides });
}

export function detailData(
  complaint: Record<string, unknown> = {},
  changes: readonly Record<string, unknown>[] = [],
  info: Record<string, unknown> = {},
): Record<string, unknown> {
  return baseDetailData({ hasPendingReports: false, reports: reportPage(), ...complaint }, changes, info);
}

export function statusPayload(complaint: Record<string, unknown>, statusChange: Record<string, unknown> | null) {
  return { updateComplaintStatus: { complaint: complaintFields(complaint), statusChange } };
}

export function hidePayload(complaint: Record<string, unknown>) {
  return { hideComplaint: { complaint: complaintFields(complaint) } };
}

export function restorePayload(complaint: Record<string, unknown>) {
  return { restoreComplaint: { complaint: complaintFields(complaint) } };
}

export function reportNode(id: string, overrides: Record<string, unknown> = {}) {
  return { id, reason: 'MISUSE', status: 'PENDING', createdAt: '2026-11-15T09:30:00-03:00', resolvedAt: null, ...overrides };
}

export function reportPage(nodes: readonly Record<string, unknown>[] = [], next: string | null = null) {
  return { nodes, pageInfo: { hasNextPage: next !== null, endCursor: next } };
}

export function resolvePayload(complaint: Record<string, unknown>, report: Record<string, unknown>) {
  return { resolveComplaintReport: { complaint: complaintFields(complaint), report } };
}
