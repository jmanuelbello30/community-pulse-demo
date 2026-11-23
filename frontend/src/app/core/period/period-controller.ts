import { Injectable, computed, inject } from '@angular/core';
import { toSignal } from '@angular/core/rxjs-interop';
import { ActivatedRoute, Router } from '@angular/router';
import { todayInReportZone } from './calendar-date';
import {
  DateRange,
  MonthOption,
  buildMonthOptions,
  formatRange,
  parsePeriodParams,
  rangeToQueryParams,
  sameRange,
} from './period';

const CUSTOM_KEY = 'custom';

/**
 * The period of a screen, read from and written to the URL (`from` / `to`). One instance per
 * page: it knows the last 12 months, the current month up to today (America/Santiago), marks
 * valid ranges that are not a month as "custom", and never searches or widens a period.
 */
@Injectable()
export class PeriodController {
  private readonly route = inject(ActivatedRoute);
  private readonly router = inject(Router);

  readonly today = todayInReportZone();
  readonly monthOptions: readonly MonthOption[] = buildMonthOptions(this.today);
  readonly customKey = CUSTOM_KEY;

  private readonly queryParams = toSignal(this.route.queryParamMap, { requireSync: false });

  private readonly parsed = computed(() => {
    const params = this.queryParams();
    return parsePeriodParams(params?.get('from') ?? null, params?.get('to') ?? null);
  });

  /** Valid URL range, or the current month. */
  readonly range = computed<DateRange>(
    () => {
      const parsed = this.parsed();
      if (parsed.kind === 'valid') {
        return parsed.range;
      }
      const [current] = this.monthOptions;
      return current?.range ?? { from: this.today, to: this.today };
    },
    { equal: sameRange },
  );

  readonly invalidUrlPeriod = computed(() => this.parsed().kind === 'invalid');

  /** Key of the month option equal to the range, or "custom" so the select never lies. */
  readonly selectedKey = computed(() => {
    const range = this.range();
    return this.monthOptions.find((option) => sameRange(option.range, range))?.key ?? CUSTOM_KEY;
  });

  readonly customLabel = computed(() =>
    this.selectedKey() === CUSTOM_KEY ? `Período personalizado: ${formatRange(this.range())}` : null,
  );

  /** Applies the month with this key. Unknown keys (the "custom" entry) change nothing. */
  selectKey(key: string): void {
    const option = this.monthOptions.find((candidate) => candidate.key === key);
    if (option !== undefined) {
      void this.router.navigate([], { queryParams: rangeToQueryParams(option.range) });
    }
  }
}
