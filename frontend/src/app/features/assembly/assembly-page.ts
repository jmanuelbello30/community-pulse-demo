import { DOCUMENT } from '@angular/common';
import { ChangeDetectionStrategy, Component, computed, effect, inject, untracked } from '@angular/core';
import { Router, RouterLink } from '@angular/router';
import { SessionService } from '../../core/auth/session.service';
import { PeriodController } from '../../core/period/period-controller';
import { rangeToQueryParams } from '../../core/period/period';
import { formatCount, formatShare } from '../../shared/format';
import { CategoryChipComponent, StatusChipComponent, SupportsChipComponent, statusLabel } from '../../shared/ui/chips';
import { LogoMarkComponent } from '../../shared/ui/brand';
import { categoryStyle } from '../../shared/ui/category-style';
import { IconComponent, IconName } from '../../shared/ui/icon';
import { PeriodSelectComponent } from '../../shared/ui/period-select';
import { StateMessageComponent } from '../../shared/ui/state-message';
import { ComplaintStatus } from '../../shared/model/complaint-types';
import { AssemblyApi } from './assembly-api';
import { AssemblyView, CategorySummary } from './assembly-model';
import { AssemblyStore } from './assembly-store';

const STATUS_ICONS: Readonly<Record<ComplaintStatus, IconName>> = {
  NEW: 'inbox',
  IN_REVIEW: 'clock',
  IN_PROGRESS: 'chart',
  RESOLVED: 'check-circle',
};

@Component({
  selector: 'cp-assembly-page',
  imports: [
    RouterLink,
    IconComponent,
    LogoMarkComponent,
    PeriodSelectComponent,
    StateMessageComponent,
    CategoryChipComponent,
    StatusChipComponent,
    SupportsChipComponent,
  ],
  providers: [AssemblyApi, AssemblyStore, PeriodController],
  changeDetection: ChangeDetectionStrategy.OnPush,
  templateUrl: './assembly-page.html',
  styleUrls: ['./assembly-page.scss', './assembly-document.scss', './assembly-table.scss', './assembly-print.scss'],
})
export class AssemblyPage {
  protected readonly store = inject(AssemblyStore);
  protected readonly period = inject(PeriodController);
  private readonly session = inject(SessionService);
  private readonly router = inject(Router);
  private readonly document = inject(DOCUMENT);

  protected readonly count = formatCount;
  protected readonly share = formatShare;
  protected readonly statusLabel = statusLabel;
  protected readonly statusIcon = (status: ComplaintStatus): IconName => STATUS_ICONS[status];
  protected readonly categoryIcon = (row: CategorySummary): IconName => categoryStyle(row.slug).icon;
  protected readonly categoryTone = (row: CategorySummary): string => categoryStyle(row.slug).tone;

  /** The report can only be printed when a report is on screen. */
  protected readonly canPrint = computed(() => this.store.state().kind === 'ready');
  protected readonly generatedBy = computed(() => this.session.user()?.name ?? null);

  /** "Volver al panel" keeps the period shown here. */
  protected readonly backParams = computed(() => rangeToQueryParams(this.period.range()));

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

  protected print(): void {
    if (this.canPrint()) {
      this.document.defaultView?.print();
    }
  }

  protected percent(value: number | null): number {
    return value === null ? 0 : Math.round(value * 1000) / 10;
  }

  /** Text equivalent of the distribution bar. */
  protected distributionLabel(view: AssemblyView): string {
    return view.hasData
      ? `Distribución por estado: ${view.statuses
          .map((entry) => `${statusLabel(entry.status)} ${entry.count} (${formatShare(entry.share)})`)
          .join('; ')}.`
      : 'Distribución por estado: sin datos.';
  }
}
