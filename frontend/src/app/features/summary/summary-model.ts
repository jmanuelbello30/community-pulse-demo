// Contract of the `complaintStats` operation (only the selected fields) and the
// presentation model derived from it.

import { CategoryRef, ComplaintStatus } from '../../shared/model/complaint-types';

export interface ComplaintStatsResponse {
  readonly period: {
    readonly from: string;
    readonly to: string;
    readonly timeZone: string;
    readonly days: number;
  };
  readonly totalComplaints: number;
  readonly supportsSum: number;
  readonly byStatus: readonly { readonly status: ComplaintStatus; readonly count: number }[];
  readonly byCategory: readonly { readonly category: CategoryRef; readonly count: number }[];
  readonly weekly: readonly {
    readonly weekStart: string;
    readonly weekEnd: string;
    readonly count: number;
  }[];
  readonly topComplaints: readonly RankedComplaint[];
}

export interface RankedComplaint {
  readonly id: string;
  readonly title: string;
  readonly status: ComplaintStatus;
  readonly anonymous: boolean;
  readonly createdAt: string;
  readonly affectedCount: number;
  readonly category: CategoryRef;
}

// ---- Presentation model ----

export interface StatusShare {
  readonly count: number;
  /** Share of the total in [0, 1]; null when the total is zero ("Sin datos"). */
  readonly share: number | null;
}

export interface WeekBar {
  readonly label: string; // "12–16 nov"
  readonly count: number;
}

export interface CategoryRow {
  readonly slug: string;
  readonly name: string;
  readonly count: number;
  readonly share: number;
}

export interface SummaryView {
  readonly periodLabel: string;
  readonly total: number;
  readonly hasData: boolean;
  readonly pending: StatusShare;
  readonly inManagement: StatusShare & { readonly inReview: number; readonly inProgress: number };
  readonly resolved: StatusShare;
  readonly weeks: readonly WeekBar[];
  readonly maxWeekCount: number;
  readonly categories: {
    readonly rows: readonly CategoryRow[];
    /** Categories with complaints in the period; rows may be only the leading subset. */
    readonly withComplaints: number;
  };
  readonly top: readonly RankedComplaint[];
  /** Sum across ALL complaints of the period, not only the ranking shown. */
  readonly supportsSumInPeriod: number;
}
