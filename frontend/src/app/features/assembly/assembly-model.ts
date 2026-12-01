// Contract of the `assemblyReport` operation (only the selected fields) and the
// presentation model of the assembly report.

import { CategoryRef, ComplaintStatus } from '../../shared/model/complaint-types';
import { RankedComplaint } from '../../shared/model/ranked-complaint';

export interface AssemblyReportResponse {
  readonly community: { readonly id: string; readonly name: string };
  readonly period: {
    readonly from: string;
    readonly to: string;
    readonly timeZone: string;
    readonly days: number;
  };
  /** Instant at which the server computed this report. */
  readonly generatedAt: string;
  readonly totalComplaints: number;
  readonly statusTotals: readonly { readonly status: ComplaintStatus; readonly count: number }[];
  readonly categories: readonly { readonly category: CategoryRef; readonly count: number }[];
  readonly prioritizedComplaints: readonly RankedComplaint[];
}

// ---- Presentation model ----

export interface StatusSummary {
  readonly status: ComplaintStatus;
  readonly count: number;
  /** Share of the period total in [0, 1]; null when the total is zero ("Sin datos"). */
  readonly share: number | null;
}

export interface CategorySummary {
  readonly slug: string;
  readonly name: string;
  readonly count: number;
  readonly share: number;
}

export interface AssemblyView {
  readonly communityName: string;
  /** "1 nov 2026 – 23 nov 2026". */
  readonly periodLabel: string;
  readonly days: number;
  /** Today (America/Santiago) is one of the days of the period, so the figures can still change. */
  readonly includesToday: boolean;
  /** "23 de noviembre de 2026, 18:45 h". */
  readonly generatedAtLabel: string;
  readonly total: number;
  readonly hasData: boolean;
  /** Share of the total for the "Total" card: 100 % with data, null (no data) with a zero total. */
  readonly totalShare: number | null;
  /** The four statuses, always in the same order. */
  readonly statuses: readonly StatusSummary[];
  /** Resolved / total; null when the total is zero. */
  readonly resolutionRate: number | null;
  /** Every category with complaints, in the order of the backend. */
  readonly categories: readonly CategorySummary[];
  /** Most supported complaints, in the order of the backend. */
  readonly ranking: readonly RankedComplaint[];
  /** The ranking has fewer rows than complaints in the period. */
  readonly rankingIsLimited: boolean;
}
