import { ChangeDetectionStrategy, Component, computed, input } from '@angular/core';
import { RouterLink } from '@angular/router';
import { formatInstantDate } from '../../core/period/calendar-date';
import { formatCount, formatShare } from '../../shared/format';
import { RankedComplaint } from '../../shared/model/ranked-complaint';
import { CategoryChipComponent, StatusChipComponent, SupportsChipComponent } from '../../shared/ui/chips';
import { IconComponent } from '../../shared/ui/icon';
import { categoryStyle } from '../../shared/ui/category-style';
import { StateMessageComponent } from '../../shared/ui/state-message';
import { CategoryRow, SummaryView } from './summary-model';

const CARD = `
  :host { display: block; }
  .card {
    height: 100%; padding: var(--space-lg); background: var(--color-surface);
    border: 1px solid var(--color-border); border-radius: var(--radius-lg); box-shadow: var(--shadow-card);
  }
  .muted { color: var(--color-text-muted); }
  .subtle { color: var(--color-text-subtle); font-size: var(--text-sm); }
`;

// ---------------------------------------------------------------- KPI cards

@Component({
  selector: 'cp-kpi-cards',
  imports: [IconComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <div class="grid">
      <article class="card">
        <header class="head">
          <h3>Total de reclamos</h3>
          <span class="icon"><cp-icon name="inbox" /></span>
        </header>
        <p class="value tabular">{{ count(view().total) }}</p>
        <p class="subtle">Reclamos visibles creados en el período.</p>
      </article>

      <article class="card">
        <header class="head">
          <h3>Nuevos</h3>
          <span class="icon warn"><cp-icon name="clock" /></span>
        </header>
        <p class="value tabular">{{ count(view().pending.count) }}</p>
        <p class="tag warn">Pendientes de revisión</p>
        <div class="meter" role="img" [attr.aria-label]="'Nuevos: ' + share(view().pending.share) + ' del total'">
          <span class="fill warn" [style.width.%]="percent(view().pending.share)"></span>
        </div>
        <p class="subtle tabular">{{ share(view().pending.share) }} del total</p>
      </article>

      <article class="card">
        <header class="head">
          <h3>En gestión</h3>
          <span class="icon info"><cp-icon name="chart" /></span>
        </header>
        <p class="value tabular">{{ count(view().inManagement.count) }}</p>
        <p class="subtle tabular">{{ share(view().inManagement.share) }} del total</p>
        <dl class="breakdown">
          <div><dt>En revisión</dt><dd class="tabular">{{ count(view().inManagement.inReview) }}</dd></div>
          <div><dt>En proceso</dt><dd class="tabular">{{ count(view().inManagement.inProgress) }}</dd></div>
        </dl>
      </article>

      <article class="card">
        <header class="head">
          <h3>Resueltos</h3>
          <span class="icon ok"><cp-icon name="check-circle" /></span>
        </header>
        <p class="value ok-text tabular">{{ count(view().resolved.count) }}</p>
        <div class="rate">
          <span>Tasa de resolución</span>
          <strong class="tabular">{{ share(view().resolved.share) }}</strong>
        </div>
        <div class="meter" role="img" [attr.aria-label]="'Tasa de resolución: ' + share(view().resolved.share)">
          <span class="fill ok" [style.width.%]="percent(view().resolved.share)"></span>
        </div>
        <p class="subtle">Reclamos creados en el período que hoy están resueltos.</p>
      </article>
    </div>
  `,
  styles: `
    ${CARD}
    .grid { display: grid; gap: var(--space-md); grid-template-columns: 1fr; }
    @media (min-width: 640px) { .grid { grid-template-columns: repeat(2, 1fr); } }
    @media (min-width: 1280px) { .grid { grid-template-columns: repeat(4, 1fr); } }
    .card { display: flex; flex-direction: column; gap: var(--space-sm); }
    .head { display: flex; align-items: center; justify-content: space-between; gap: var(--space-sm); }
    h3 { font-family: var(--font-body); font-size: var(--text-xs); font-weight: 600; letter-spacing: 0.06em; text-transform: uppercase; color: var(--color-text-subtle); }
    .icon { display: inline-flex; padding: 0.5rem; border-radius: var(--radius-md); background: var(--color-surface-muted); color: var(--color-primary-strong); }
    .icon.warn { background: var(--color-warning-bg); color: var(--color-warning-text); }
    .icon.info { background: var(--color-info-bg); color: var(--color-info-text); }
    .icon.ok { background: var(--color-mint); color: var(--color-primary-strong); }
    .value { font-family: var(--font-heading); font-size: var(--text-display); font-weight: 700; line-height: 1.1; }
    .ok-text { color: var(--color-primary-strong); }
    .tag { align-self: flex-start; padding: 0.125rem 0.625rem; border-radius: var(--radius-full); font-size: var(--text-xs); font-weight: 600; }
    .tag.warn { background: var(--color-warning-bg); color: var(--color-warning-text); }
    .meter { height: 0.5rem; border-radius: var(--radius-full); background: var(--color-surface-muted); overflow: hidden; margin-top: auto; }
    .fill { display: block; height: 100%; border-radius: var(--radius-full); }
    .fill.warn { background: var(--color-warning); }
    .fill.ok { background: var(--color-primary-strong); }
    .rate { display: flex; justify-content: space-between; font-size: var(--text-sm); color: var(--color-text-muted); margin-top: auto; }
    .rate strong { color: var(--color-primary-strong); }
    .breakdown { margin: var(--space-sm) 0 0; padding-top: var(--space-sm); border-top: 1px solid var(--color-border); display: grid; gap: 0.5rem; }
    .breakdown div { display: flex; justify-content: space-between; font-size: var(--text-sm); }
    .breakdown dt { color: var(--color-text-muted); }
    .breakdown dd { margin: 0; font-weight: 600; }
  `,
})
export class KpiCardsComponent {
  readonly view = input.required<SummaryView>();
  protected count = formatCount;
  protected share = formatShare;
  protected percent(value: number | null): number {
    return value === null ? 0 : Math.round(value * 1000) / 10;
  }
}

// ------------------------------------------------------------ Weekly chart

const DENSE_WEEKS = 12;

@Component({
  selector: 'cp-weekly-chart',
  imports: [StateMessageComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <section class="card" aria-labelledby="weekly-title">
      <header class="head">
        <div>
          <h2 id="weekly-title">Evolución semanal de reclamos</h2>
          <p class="subtle">Reclamos creados por semana, de lunes a domingo; las semanas de los extremos se acotan al período.</p>
        </div>
        <span class="total tabular">Total: {{ count(view().total) }}</span>
      </header>

      @if (view().hasData) {
        <figure>
          <figcaption class="visually-hidden">
            Gráfico de barras con los reclamos creados en cada semana del período {{ view().periodLabel }}.
          </figcaption>
          <div class="bars" aria-hidden="true" [class.dense]="dense()">
            @for (week of view().weeks; track $index) {
              <div class="col">
                @if (!dense()) {
                  <span class="num tabular">{{ week.count }}</span>
                }
                <span
                  class="bar"
                  [class.max]="week.count === view().maxWeekCount && week.count > 0"
                  [style.height.%]="height(week.count)"
                ></span>
                <span class="label">{{ showLabel($index) ? week.label : '' }}</span>
              </div>
            }
          </div>
          <table class="visually-hidden">
            <caption>Reclamos por semana</caption>
            <thead><tr><th scope="col">Semana</th><th scope="col">Reclamos</th></tr></thead>
            <tbody>
              @for (week of view().weeks; track $index) {
                <tr><th scope="row">{{ week.label }}</th><td>{{ week.count }}</td></tr>
              }
            </tbody>
          </table>
        </figure>
        <p class="foot subtle">{{ view().weeks.length }} {{ view().weeks.length === 1 ? 'semana' : 'semanas' }} en el período.</p>
      } @else {
        <cp-state-message icon="chart" title="Sin reclamos en este período" text="No hay reclamos creados entre las fechas seleccionadas, por lo que el gráfico semanal no tiene datos." />
      }
    </section>
  `,
  styles: `
    ${CARD}
    .head { display: flex; justify-content: space-between; gap: var(--space-md); align-items: flex-start; }
    h2 { font-size: var(--text-xl); }
    .total { padding: 0.25rem 0.75rem; border-radius: var(--radius-full); background: var(--color-surface-muted); font-size: var(--text-xs); font-weight: 600; white-space: nowrap; }
    figure { margin: var(--space-lg) 0 0; }
    .bars { display: flex; align-items: stretch; gap: 0.5rem; height: 13rem; border-bottom: 1.5px solid var(--color-border-strong); }
    .bars.dense { gap: 2px; }
    .col { flex: 1 1 0; min-width: 0; display: grid; grid-template-rows: auto 1fr auto; justify-items: center; position: relative; }
    .col .bar { align-self: end; width: min(3.5rem, 80%); min-height: 2px; border-radius: 6px 6px 0 0; background: #3e6657; }
    .bars.dense .col .bar { width: 100%; border-radius: 2px 2px 0 0; }
    .col .bar.max { background: var(--color-primary-strong); }
    .num { font-size: var(--text-sm); font-weight: 700; padding-bottom: 0.25rem; }
    .label { position: absolute; top: 100%; margin-top: 0.375rem; width: max-content; max-width: 6rem; font-size: var(--text-xs); color: var(--color-text-muted); text-align: center; }
    .bars.dense .label { max-width: none; }
    figure .bars { margin-bottom: 2.25rem; }
    .foot { margin-top: var(--space-sm); padding-top: var(--space-sm); border-top: 1px solid var(--color-border); }
    @media (max-width: 480px) { .col .label { font-size: 0.625rem; max-width: 3.5rem; } }
  `,
})
export class WeeklyChartComponent {
  readonly view = input.required<SummaryView>();
  protected count = formatCount;
  protected readonly dense = computed(() => this.view().weeks.length > DENSE_WEEKS);

  protected height(value: number): number {
    const max = this.view().maxWeekCount;
    return max === 0 ? 0 : Math.max((value / max) * 88, value > 0 ? 3 : 0);
  }

  /** Dense charts label only the first, middle and last weeks to stay legible. */
  protected showLabel(index: number): boolean {
    if (!this.dense()) {
      return true;
    }
    const last = this.view().weeks.length - 1;
    return index === 0 || index === last || index === Math.floor(last / 2);
  }
}

// ----------------------------------------------------------- Category block

@Component({
  selector: 'cp-category-block',
  imports: [IconComponent, StateMessageComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <section class="card" aria-labelledby="categories-title">
      <header>
        <h2 id="categories-title">Categorías principales</h2>
        <p class="subtle">{{ caption() }}</p>
      </header>

      @if (view().categories.rows.length > 0) {
        <ul>
          @for (row of view().categories.rows; track row.slug) {
            <li>
              <div class="row-head">
                <span class="name"><cp-icon [name]="style(row).icon" [class]="'tone-' + style(row).tone" />{{ row.name }}</span>
                <span class="tabular count"><strong>{{ row.count }}</strong><span class="subtle">({{ share(row.share) }})</span></span>
              </div>
              <div class="meter" role="img" [attr.aria-label]="row.name + ': ' + row.count + ' reclamos, ' + share(row.share)">
                <span class="fill" [class]="'fill tone-' + style(row).tone" [style.width.%]="row.share * 100"></span>
              </div>
            </li>
          }
        </ul>
      } @else {
        <cp-state-message icon="chart" title="Sin reclamos por categoría" text="No hay reclamos en este período, así que no hay categorías que mostrar." />
      }
    </section>
  `,
  styles: `
    ${CARD}
    h2 { font-size: var(--text-xl); }
    ul { list-style: none; margin: var(--space-lg) 0 0; padding: 0; display: grid; gap: var(--space-md); }
    .row-head { display: flex; justify-content: space-between; gap: var(--space-sm); margin-bottom: 0.375rem; font-size: var(--text-sm); }
    .count { display: inline-flex; gap: 0.375rem; }
    .name { display: inline-flex; align-items: center; gap: 0.5rem; font-weight: 500; --icon-size: 1rem; }
    .meter { height: 0.625rem; border-radius: var(--radius-full); background: var(--color-surface-muted); overflow: hidden; }
    .fill { display: block; height: 100%; border-radius: var(--radius-full); background: var(--color-primary-strong); }
    .fill.tone-info { background: var(--color-info); }
    .fill.tone-warning { background: var(--color-warning); }
    .fill.tone-category { background: var(--color-category); }
    .fill.tone-neutral { background: #3e6657; }
    .tone-info { color: var(--color-info); } .tone-warning { color: var(--color-warning-text); }
    .tone-category { color: var(--color-category); } .tone-primary { color: var(--color-primary-strong); } .tone-neutral { color: var(--color-text-muted); }
  `,
})
export class CategoryBlockComponent {
  readonly view = input.required<SummaryView>();
  protected share = formatShare;
  protected style = (row: CategoryRow) => categoryStyle(row.slug);

  protected readonly caption = computed(() => {
    const shown = this.view().categories.rows.length;
    if (shown === 0) {
      return 'Reclamos por categoría del período.';
    }
    return shown === 1 ? 'La categoría con más reclamos' : `Las ${shown} categorías con más reclamos`;
  });
}

// ----------------------------------------------------------- Top complaints

@Component({
  selector: 'cp-top-complaints',
  imports: [RouterLink, IconComponent, StatusChipComponent, CategoryChipComponent, SupportsChipComponent, StateMessageComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <section class="card" aria-labelledby="top-title">
      <header class="head">
        <div>
          <h2 id="top-title">Problemas con más apoyos</h2>
          <p class="subtle">Reclamos del período ordenados por apoyos recibidos; a igualdad, el más reciente primero.</p>
        </div>
      </header>

      @if (view().top.length > 0) {
        <ol>
          @for (item of view().top; track item.id) {
            <li>
              <div class="supports"><cp-supports-chip [count]="item.affectedCount" /></div>
              <div class="main">
                <div class="chips">
                  <cp-category-chip [slug]="item.category.slug" [name]="item.category.name" />
                  <cp-status-chip [status]="item.status" />
                  @if (item.hasPendingReports) {
                    <span class="pending-report">Denuncia pendiente</span>
                  }
                  @if (item.anonymous) {
                    <span class="anon"><cp-icon name="eye-off" /> Publicación anónima</span>
                  }
                </div>
                <h3>{{ item.title }}</h3>
                <p class="subtle">Creado el {{ date(item) }}</p>
              </div>
              <a class="review" [routerLink]="['/resumen/reclamos', item.id]" queryParamsHandling="preserve" [attr.aria-label]="'Revisar problema: ' + item.title">
                Revisar problema <cp-icon name="chevron-right" />
              </a>
            </li>
          }
        </ol>
        <p class="foot subtle">
          <strong class="tabular">{{ count(view().supportsSumInPeriod) }}</strong>
          {{ view().supportsSumInPeriod === 1 ? 'apoyo' : 'apoyos' }} entre los reclamos del período.
          No representa residentes únicos.
        </p>
      } @else {
        <cp-state-message icon="inbox" title="Sin reclamos en este período" text="No hay reclamos creados entre las fechas seleccionadas." />
      }
    </section>
  `,
  styles: `
    ${CARD}
    .card { padding: 0; overflow: hidden; }
    .head { padding: var(--space-lg); border-bottom: 1px solid var(--color-border); }
    h2 { font-size: var(--text-xl); }
    ol { list-style: none; margin: 0; padding: 0; }
    li { display: grid; gap: var(--space-md); padding: var(--space-md) var(--space-lg); border-bottom: 1px solid var(--color-border); grid-template-columns: 1fr; }
    @media (min-width: 768px) { li { grid-template-columns: auto 1fr auto; align-items: center; } }
    .chips { display: flex; flex-wrap: wrap; align-items: center; gap: 0.5rem; margin-bottom: 0.5rem; }
    .anon { display: inline-flex; align-items: center; gap: 0.375rem; padding: 0.125rem 0.625rem; border-radius: var(--radius-full); background: var(--color-surface-muted); color: var(--color-text-muted); font-size: var(--text-xs); font-weight: 500; --icon-size: 0.875rem; }
    .pending-report { padding: 0.125rem 0.625rem; border: 1px solid var(--color-warning-border); border-radius: var(--radius-full); background: var(--color-warning-bg); color: var(--color-warning-text); font-size: var(--text-xs); font-weight: 600; line-height: 1.25rem; }
    h3 { font-size: var(--text-lg); font-weight: 600; line-height: 1.35; overflow-wrap: anywhere; }
    .review { display: inline-flex; align-items: center; justify-content: center; gap: 0.375rem; min-height: var(--control-height); padding: 0 var(--space-md); border-radius: var(--radius-lg); background: var(--color-mint); color: var(--color-primary-strong-hover); font-weight: 600; text-decoration: none; white-space: nowrap; }
    .review:hover { background: var(--color-forest); color: #fff; }
    .foot { padding: var(--space-md) var(--space-lg); background: var(--color-canvas); }
    .card > cp-state-message { display: block; padding: var(--space-lg); }
  `,
})
export class TopComplaintsComponent {
  readonly view = input.required<SummaryView>();
  protected count = formatCount;
  protected date = (item: RankedComplaint): string => formatInstantDate(item.createdAt);
}
