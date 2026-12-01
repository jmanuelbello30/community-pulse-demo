import { ParamMap, Params } from '@angular/router';
import { COMPLAINT_STATUSES, ComplaintStatus } from '../../shared/model/complaint-types';

/** Filters and page of the administrative list. The URL is the source of truth. */

export const VISIBILITIES = ['all', 'visible', 'hidden'] as const;
export type Visibility = (typeof VISIBILITIES)[number];

export interface ListFilters {
  readonly category: string | null;
  readonly status: ComplaintStatus | null;
  readonly visibility: Visibility;
  readonly pendingReports: boolean;
}

export type PageRequest =
  | { readonly kind: 'first' }
  | { readonly kind: 'after'; readonly cursor: string }
  | { readonly kind: 'before'; readonly cursor: string };

export interface ListQuery extends ListFilters {
  readonly page: PageRequest;
}

export const DEFAULT_FILTERS: ListFilters = { category: null, status: null, visibility: 'all', pendingReports: false };
export const FIRST_PAGE: PageRequest = { kind: 'first' };

const STATUS_PARAMS: Readonly<Record<ComplaintStatus, string>> = {
  NEW: 'new',
  IN_REVIEW: 'in_review',
  IN_PROGRESS: 'in_progress',
  RESOLVED: 'resolved',
};

const CATEGORY_ID = /^[1-9]\d{0,17}$/;
const CURSOR = /^[A-Za-z0-9_-]{1,100}$/;

export function statusFromParam(value: string): ComplaintStatus | null {
  return COMPLAINT_STATUSES.find((status) => STATUS_PARAMS[status] === value) ?? null;
}

export function statusToParam(status: ComplaintStatus): string {
  return STATUS_PARAMS[status];
}

export interface ParsedQuery {
  readonly query: ListQuery;
  /** True when some parameter of the URL was invalid and therefore ignored. */
  readonly ignored: boolean;
}

/** Reads the URL parameters; anything unusable is ignored and reported, never guessed. */
export function parseListQuery(params: ParamMap): ParsedQuery {
  let ignored = false;

  const single = (key: string): string | null => {
    const values = params.getAll(key);
    if (values.length === 0) {
      return null;
    }
    const [value] = values;
    if (values.length > 1 || value === undefined) {
      ignored = true;
      return null;
    }
    return value;
  };

  const rawCategory = single('category');
  const category = rawCategory !== null && CATEGORY_ID.test(rawCategory) ? rawCategory : null;
  ignored ||= rawCategory !== null && category === null;

  const rawStatus = single('status');
  const status = rawStatus === null ? null : statusFromParam(rawStatus);
  ignored ||= rawStatus !== null && status === null;

  const rawVisibility = single('visibility');
  const visibility = VISIBILITIES.find((candidate) => candidate === rawVisibility) ?? DEFAULT_FILTERS.visibility;
  ignored ||= rawVisibility !== null && !VISIBILITIES.some((candidate) => candidate === rawVisibility);
  const rawReports = single('reports');
  const pendingReports = rawReports === 'pending';
  ignored ||= rawReports !== null && !pendingReports;

  const after = single('after');
  const before = single('before');
  let page: PageRequest = FIRST_PAGE;
  if (after !== null && before !== null) {
    ignored = true;
  } else if (after !== null) {
    if (CURSOR.test(after)) {
      page = { kind: 'after', cursor: after };
    } else {
      ignored = true;
    }
  } else if (before !== null) {
    if (CURSOR.test(before)) {
      page = { kind: 'before', cursor: before };
    } else {
      ignored = true;
    }
  }

  return { query: { category, status, visibility, pendingReports, page }, ignored };
}

/** URL parameters for a query; defaults are omitted. */
export function toQueryParams(query: ListQuery): Params {
  const params: Params = {};
  if (query.category !== null) {
    params['category'] = query.category;
  }
  if (query.status !== null) {
    params['status'] = statusToParam(query.status);
  }
  if (query.visibility !== DEFAULT_FILTERS.visibility) {
    params['visibility'] = query.visibility;
  }
  if (query.pendingReports) {
    params['reports'] = 'pending';
  }
  if (query.page.kind === 'after') {
    params['after'] = query.page.cursor;
  } else if (query.page.kind === 'before') {
    params['before'] = query.page.cursor;
  }
  return params;
}

export function samePage(a: PageRequest, b: PageRequest): boolean {
  if (a.kind === 'first') {
    return b.kind === 'first';
  }
  return b.kind === a.kind && b.cursor === a.cursor;
}

export function sameQuery(a: ListQuery, b: ListQuery): boolean {
  return (
    a.category === b.category && a.status === b.status && a.visibility === b.visibility &&
    a.pendingReports === b.pendingReports && samePage(a.page, b.page)
  );
}

export function hasActiveFilters(filters: ListFilters): boolean {
  return (
    filters.category !== DEFAULT_FILTERS.category ||
    filters.status !== DEFAULT_FILTERS.status ||
    filters.visibility !== DEFAULT_FILTERS.visibility || filters.pendingReports
  );
}

export interface FilterTarget {
  readonly category: { readonly id: string };
  readonly status: ComplaintStatus;
  readonly hidden: boolean;
  readonly hasPendingReports: boolean;
}

/** Whether a complaint belongs in a list with these filters. */
export function matchesFilters(complaint: FilterTarget, filters: ListFilters): boolean {
  return (
    (filters.category === null || filters.category === complaint.category.id) &&
    (filters.status === null || filters.status === complaint.status) &&
    (filters.visibility === 'all' || (filters.visibility === 'hidden') === complaint.hidden) &&
    (!filters.pendingReports || complaint.hasPendingReports)
  );
}
