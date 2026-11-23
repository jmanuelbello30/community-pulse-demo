import { CalendarDate, compareDates, formatLongInstant, parseIsoDate } from '../../core/period/calendar-date';
import { formatRange } from '../../core/period/period';
import { COMPLAINT_STATUSES, ComplaintStatus } from '../../shared/model/complaint-types';
import { AssemblyReportResponse, AssemblyView, CategorySummary, StatusSummary } from './assembly-model';

function share(count: number, total: number): number | null {
  return total === 0 ? null : count / total;
}

function countOf(response: AssemblyReportResponse, status: ComplaintStatus): number {
  return response.statusTotals.find((row) => row.status === status)?.count ?? 0;
}

/** The label of an effective period, falling back to the raw days if they cannot be read. */
function periodLabel(from: string, to: string): string {
  const start = parseIsoDate(from);
  const end = parseIsoDate(to);
  return start !== null && end !== null ? formatRange({ from: start, to: end }) : `${from} – ${to}`;
}

function containsDay(from: string, to: string, day: CalendarDate): boolean {
  const start = parseIsoDate(from);
  const end = parseIsoDate(to);
  return start !== null && end !== null && compareDates(start, day) <= 0 && compareDates(end, day) >= 0;
}

export function toAssemblyView(response: AssemblyReportResponse, today: CalendarDate): AssemblyView {
  const total = response.totalComplaints;

  const statuses: StatusSummary[] = COMPLAINT_STATUSES.map((status) => {
    const count = countOf(response, status);
    return { status, count, share: share(count, total) };
  });
  const resolved = statuses.find((entry) => entry.status === 'RESOLVED');

  // Every category with complaints, exactly in the order the backend sends them.
  const categories: CategorySummary[] = response.categories
    .filter((row) => row.count > 0)
    .map((row) => ({
      slug: row.category.slug,
      name: row.category.name,
      count: row.count,
      share: total === 0 ? 0 : row.count / total,
    }));

  return {
    communityName: response.community.name,
    periodLabel: periodLabel(response.period.from, response.period.to),
    days: response.period.days,
    includesToday: containsDay(response.period.from, response.period.to, today),
    generatedAtLabel: formatLongInstant(response.generatedAt),
    total,
    hasData: total > 0,
    totalShare: total === 0 ? null : 1,
    statuses,
    resolutionRate: resolved?.share ?? null,
    categories,
    ranking: response.prioritizedComplaints,
    rankingIsLimited: total > response.prioritizedComplaints.length,
  };
}
