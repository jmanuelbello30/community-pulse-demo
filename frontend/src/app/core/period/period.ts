import {
  CalendarDate,
  compareDates,
  firstOfMonth,
  formatIsoDate,
  formatShortDate,
  inclusiveDays,
  lastOfMonth,
  monthName,
  parseIsoDate,
  sameDate,
  shiftMonth,
} from './calendar-date';

/** Both ends included, in days of the America/Santiago calendar. */
export interface DateRange {
  readonly from: CalendarDate;
  readonly to: CalendarDate;
}

/** Longest period the API accepts (ReportPeriod::MAX_DAYS). */
export const MAX_PERIOD_DAYS = 366;
export const MONTH_OPTION_COUNT = 12;

export interface MonthOption {
  readonly key: string; // YYYY-MM
  readonly label: string; // "Noviembre 2026"
  readonly range: DateRange;
}

export function capitalize(text: string): string {
  return text.charAt(0).toUpperCase() + text.slice(1);
}

/**
 * The last `count` calendar months, newest first. The current month ends today,
 * so it never includes future weeks with no data yet.
 */
export function buildMonthOptions(today: CalendarDate, count: number = MONTH_OPTION_COUNT): MonthOption[] {
  return Array.from({ length: count }, (_, offset) => {
    const { year, month } = shiftMonth(today.year, today.month, -offset);
    const monthEnd = lastOfMonth(year, month);
    const to = offset === 0 ? today : monthEnd;
    return {
      key: `${year}-${String(month).padStart(2, '0')}`,
      label: `${capitalize(monthName(month))} ${year}`,
      range: { from: firstOfMonth(year, month), to },
    };
  });
}

export function sameRange(a: DateRange, b: DateRange): boolean {
  return sameDate(a.from, b.from) && sameDate(a.to, b.to);
}

export function rangeDays(range: DateRange): number {
  return inclusiveDays(range.from, range.to);
}

export function isValidRange(range: DateRange): boolean {
  return compareDates(range.from, range.to) <= 0 && rangeDays(range) <= MAX_PERIOD_DAYS;
}

/** "1 nov 2026 – 18 nov 2026". */
export function formatRange(range: DateRange): string {
  return `${formatShortDate(range.from)} – ${formatShortDate(range.to)}`;
}

export type PeriodParams =
  | { readonly kind: 'default' }
  | { readonly kind: 'valid'; readonly range: DateRange }
  | { readonly kind: 'invalid' };

/**
 * Reads `from` and `to` from the URL. Nothing is trusted: both must be real calendar
 * days, in order, spanning at most 366 days. A half-specified or malformed pair is
 * "invalid" so the page can say so instead of guessing.
 */
export function parsePeriodParams(from: string | null, to: string | null): PeriodParams {
  if (from === null && to === null) {
    return { kind: 'default' };
  }
  if (from === null || to === null) {
    return { kind: 'invalid' };
  }
  const start = parseIsoDate(from);
  const end = parseIsoDate(to);
  if (start === null || end === null) {
    return { kind: 'invalid' };
  }
  const range: DateRange = { from: start, to: end };
  return isValidRange(range) ? { kind: 'valid', range } : { kind: 'invalid' };
}

export function rangeToQueryParams(range: DateRange): { from: string; to: string } {
  return { from: formatIsoDate(range.from), to: formatIsoDate(range.to) };
}
