import { ChangeDetectionStrategy, Component, computed, effect, inject, untracked } from '@angular/core';
import { toSignal } from '@angular/core/rxjs-interop';
import { ActivatedRoute, Router } from '@angular/router';
import { todayInReportZone } from '../../core/period/calendar-date';
import {
  DateRange,
  buildMonthOptions,
  formatRange,
  parsePeriodParams,
  rangeToQueryParams,
  sameRange,
} from '../../core/period/period';
import { IconComponent } from '../../shared/ui/icon';
import { StateMessageComponent } from '../../shared/ui/state-message';
import { SummaryApi } from './summary-api';
import { CategoryBlockComponent, KpiCardsComponent, TopComplaintsComponent, WeeklyChartComponent } from './summary-blocks';
import { SummaryStore } from './summary-store';

const CUSTOM_KEY = 'custom';

@Component({
  selector: 'cp-summary-page',
  imports: [
    IconComponent,
    StateMessageComponent,
    KpiCardsComponent,
    WeeklyChartComponent,
    CategoryBlockComponent,
    TopComplaintsComponent,
  ],
  providers: [SummaryApi, SummaryStore],
  changeDetection: ChangeDetectionStrategy.OnPush,
  templateUrl: './summary-page.html',
  styleUrl: './summary-page.scss',
})
export class SummaryPage {
  private readonly route = inject(ActivatedRoute);
  private readonly router = inject(Router);
  protected readonly store = inject(SummaryStore);

  private readonly today = todayInReportZone();
  protected readonly monthOptions = buildMonthOptions(this.today);

  private readonly queryParams = toSignal(this.route.queryParamMap, { requireSync: false });

  private readonly parsed = computed(() => {
    const params = this.queryParams();
    return parsePeriodParams(params?.get('from') ?? null, params?.get('to') ?? null);
  });

  /** Valid URL range, or the current month. Nothing is searched or widened to find data. */
  protected readonly range = computed<DateRange>(
    () => {
      const parsed = this.parsed();
      return parsed.kind === 'valid' ? parsed.range : this.defaultRange();
    },
    { equal: sameRange },
  );

  protected readonly invalidUrlPeriod = computed(() => this.parsed().kind === 'invalid');

  /** Key of the month option equal to the range, or "custom" so the select never lies. */
  protected readonly selectedKey = computed(() => {
    const range = this.range();
    return this.monthOptions.find((option) => sameRange(option.range, range))?.key ?? CUSTOM_KEY;
  });

  protected readonly customLabel = computed(() =>
    this.selectedKey() === CUSTOM_KEY ? `Período personalizado: ${formatRange(this.range())}` : null,
  );
  protected readonly customKey = CUSTOM_KEY;

  constructor() {
    effect(() => {
      const range = this.range();
      untracked(() => this.store.load(range));
    });

    effect(() => {
      const state = this.store.state();
      if (state.kind === 'error' && state.failure === 'forbidden') {
        void this.router.navigateByUrl('/sin-acceso');
      }
    });
  }

  private defaultRange(): DateRange {
    const [current] = this.monthOptions;
    return current?.range ?? { from: this.today, to: this.today };
  }

  protected changePeriod(event: Event): void {
    const target = event.target;
    if (!(target instanceof HTMLSelectElement)) {
      return;
    }
    const key = target.value;
    const option = this.monthOptions.find((candidate) => candidate.key === key);
    if (option === undefined) {
      return;
    }
    void this.router.navigate([], { queryParams: rangeToQueryParams(option.range) });
  }

  protected reload(): void {
    this.store.load(this.range());
  }
}
