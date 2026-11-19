import { CalendarDate, parseIsoDate, shortMonthName } from '../../core/period/calendar-date';
import { ComplaintStatus } from '../../shared/model/complaint-types';
import { CategoryRow, ComplaintStatsResponse, StatusShare, SummaryView, WeekBar } from './summary-model';

/** How many leading categories the block lists (a subset of the catalog). */
export const CATEGORY_ROWS_SHOWN = 4;

function share(count: number, total: number): number | null {
  return total === 0 ? null : count / total;
}

function statusCount(response: ComplaintStatsResponse, status: ComplaintStatus): number {
  return response.byStatus.find((row) => row.status === status)?.count ?? 0;
}

/** "12–16 nov", "28 oct–3 nov" or "12 nov" for a single day. */
export function formatWeekLabel(weekStart: string, weekEnd: string): string {
  const start = parseIsoDate(weekStart);
  const end = parseIsoDate(weekEnd);
  if (start === null || end === null) {
    return `${weekStart} – ${weekEnd}`;
  }
  const label = (date: CalendarDate): string => `${date.day} ${shortMonthName(date.month)}`;
  if (start.year === end.year && start.month === end.month && start.day === end.day) {
    return label(start);
  }
  if (start.year === end.year && start.month === end.month) {
    return `${start.day}–${end.day} ${shortMonthName(end.month)}`;
  }
  return `${label(start)}–${label(end)}`;
}

export function toSummaryView(response: ComplaintStatsResponse, periodLabel: string): SummaryView {
  const total = response.totalComplaints;
  const inReview = statusCount(response, 'IN_REVIEW');
  const inProgress = statusCount(response, 'IN_PROGRESS');
  const managing = inReview + inProgress;

  const pendingCount = statusCount(response, 'NEW');
  const pending: StatusShare = { count: pendingCount, share: share(pendingCount, total) };
  const resolvedCount = statusCount(response, 'RESOLVED');
  const resolved: StatusShare = { count: resolvedCount, share: share(resolvedCount, total) };

  const weeks: WeekBar[] = response.weekly.map((week) => ({
    label: formatWeekLabel(week.weekStart, week.weekEnd),
    count: week.count,
  }));

  const withComplaints = response.byCategory.filter((row) => row.count > 0);
  const rows: CategoryRow[] = withComplaints.slice(0, CATEGORY_ROWS_SHOWN).map((row) => ({
    slug: row.category.slug,
    name: row.category.name,
    count: row.count,
    share: total === 0 ? 0 : row.count / total,
  }));

  return {
    periodLabel,
    total,
    hasData: total > 0,
    pending,
    inManagement: { count: managing, share: share(managing, total), inReview, inProgress },
    resolved,
    weeks,
    maxWeekCount: weeks.reduce((max, week) => Math.max(max, week.count), 0),
    categories: { rows, withComplaints: withComplaints.length },
    top: response.topComplaints,
    supportsSumInPeriod: response.supportsSum,
  };
}
