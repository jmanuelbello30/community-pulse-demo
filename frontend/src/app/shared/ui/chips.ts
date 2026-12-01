import { ChangeDetectionStrategy, Component, computed, input } from '@angular/core';
import { ComplaintStatus } from '../model/complaint-types';
import { IconComponent } from './icon';
import { Tone, categoryStyle } from './category-style';

const STATUS_LABELS: Readonly<Record<ComplaintStatus, string>> = {
  NEW: 'Nuevo',
  IN_REVIEW: 'En revisión',
  IN_PROGRESS: 'En proceso',
  RESOLVED: 'Resuelto',
};

export function statusLabel(status: ComplaintStatus): string {
  return STATUS_LABELS[status];
}

const STATUS_TONES: Readonly<Record<ComplaintStatus, Tone>> = {
  NEW: 'neutral',
  IN_REVIEW: 'warning',
  IN_PROGRESS: 'info',
  RESOLVED: 'primary',
};

const CHIP_STYLES = `
  :host { display: inline-flex; }
  .chip {
    display: inline-flex; align-items: center; gap: 0.375rem;
    padding: 0.125rem 0.625rem; border-radius: var(--radius-full);
    font-size: var(--text-xs); font-weight: 600; line-height: 1.25rem; white-space: nowrap;
    border: 1px solid transparent; --icon-size: 0.875rem;
  }
  .dot { width: 0.4rem; height: 0.4rem; border-radius: 50%; background: currentColor; }
  .tone-neutral { background: var(--color-surface-muted); color: var(--color-text-muted); border-color: var(--color-border); }
  .tone-primary { background: var(--color-mint); color: var(--color-primary-strong-hover); border-color: var(--color-mint-subtle); }
  .tone-info { background: var(--color-info-bg); color: var(--color-info-text); border-color: var(--color-info-border); }
  .tone-warning { background: var(--color-warning-bg); color: var(--color-warning-text); border-color: var(--color-warning-border); }
  .tone-danger { background: var(--color-danger-bg); color: var(--color-danger-text); border-color: var(--color-danger-border); }
  .tone-category { background: var(--color-category-bg); color: var(--color-category-text); border-color: #ede9fe; }
`;

/** Status as text plus a dot: color is never the only signal. */
@Component({
  selector: 'cp-status-chip',
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `<span class="chip" [class]="'chip tone-' + tone()"><span class="dot" aria-hidden="true"></span>{{ label() }}</span>`,
  styles: CHIP_STYLES,
})
export class StatusChipComponent {
  readonly status = input.required<ComplaintStatus>();
  protected readonly label = computed(() => statusLabel(this.status()));
  protected readonly tone = computed(() => STATUS_TONES[this.status()]);
}

@Component({
  selector: 'cp-category-chip',
  imports: [IconComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `<span class="chip" [class]="'chip tone-' + style().tone"
    ><cp-icon [name]="style().icon" />{{ name() }}</span
  >`,
  styles: CHIP_STYLES,
})
export class CategoryChipComponent {
  readonly slug = input.required<string>();
  readonly name = input.required<string>();
  protected readonly style = computed(() => categoryStyle(this.slug()));
}

@Component({
  selector: 'cp-reported-complaint-chip',
  changeDetection: ChangeDetectionStrategy.OnPush,
  host: { class: 'report-badge' },
  template: `<span class="chip tone-danger">Reclamo denunciado</span>`,
  styles: CHIP_STYLES,
})
export class ReportedComplaintChipComponent {}

@Component({
  selector: 'cp-supports-chip',
  imports: [IconComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `<span class="chip tone-primary"
    ><cp-icon name="users" /><span class="tabular">{{ count() }}</span> {{ count() === 1 ? 'apoyo' : 'apoyos' }}</span
  >`,
  styles: CHIP_STYLES,
})
export class SupportsChipComponent {
  readonly count = input.required<number>();
}
