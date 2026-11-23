import { ChangeDetectionStrategy, Component, effect, inject, untracked } from '@angular/core';
import { Router } from '@angular/router';
import { PeriodController } from '../../core/period/period-controller';
import { PeriodSelectComponent } from '../../shared/ui/period-select';
import { StateMessageComponent } from '../../shared/ui/state-message';
import { SummaryApi } from './summary-api';
import { CategoryBlockComponent, KpiCardsComponent, TopComplaintsComponent, WeeklyChartComponent } from './summary-blocks';
import { SummaryStore } from './summary-store';

@Component({
  selector: 'cp-summary-page',
  imports: [
    PeriodSelectComponent,
    StateMessageComponent,
    KpiCardsComponent,
    WeeklyChartComponent,
    CategoryBlockComponent,
    TopComplaintsComponent,
  ],
  providers: [SummaryApi, SummaryStore, PeriodController],
  changeDetection: ChangeDetectionStrategy.OnPush,
  templateUrl: './summary-page.html',
  styleUrl: './summary-page.scss',
})
export class SummaryPage {
  private readonly router = inject(Router);
  protected readonly store = inject(SummaryStore);
  protected readonly period = inject(PeriodController);

  constructor() {
    effect(() => {
      const range = this.period.range();
      untracked(() => this.store.load(range));
    });

    effect(() => {
      const state = this.store.state();
      if (state.kind === 'error' && state.failure === 'forbidden') {
        void this.router.navigateByUrl('/sin-acceso');
      }
    });
  }

  protected reload(): void {
    this.store.load(this.period.range());
  }
}
