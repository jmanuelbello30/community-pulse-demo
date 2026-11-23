import { ChangeDetectionStrategy, Component, inject, signal } from '@angular/core';
import { PeriodController } from '../../core/period/period-controller';
import { IconComponent } from './icon';

/** Month selector of a page. Needs a `PeriodController` provided by the page. */
@Component({
  selector: 'cp-period-select',
  imports: [IconComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  host: {
    '[class.keyboard]': 'keyboard()',
    '(document:keydown)': 'onKey($event)',
    '(document:pointerdown)': 'keyboard.set(false)',
  },
  template: `
    <div class="period">
      <label for="period">Período</label>
      <div class="select">
        <cp-icon name="calendar" />
        <select id="period" [value]="period.selectedKey()" (change)="change($event)">
          @if (period.customLabel(); as label) {
            <option [value]="period.customKey" selected disabled>{{ label }}</option>
          }
          @for (option of period.monthOptions; track option.key) {
            <option [value]="option.key" [selected]="option.key === period.selectedKey()">{{ option.label }}</option>
          }
        </select>
        <cp-icon name="chevron-down" class="caret" />
      </div>
    </div>
  `,
  styles: `
    :host { display: block; min-width: 0; max-width: 100%; }
    label { display: block; margin-bottom: 0.25rem; font-size: var(--text-xs); font-weight: 600; color: var(--color-text-subtle); }
    .select {
      position: relative; display: flex; align-items: center; min-width: min(14rem, 100%);
      border: 1px solid var(--color-border-strong); border-radius: var(--radius-lg);
      background: var(--color-surface); color: var(--color-primary-strong);
    }
    select {
      flex: 1; min-width: 0; text-overflow: ellipsis; min-height: var(--control-height); padding: 0 2.5rem; border: 0; border-radius: var(--radius-lg);
      appearance: none; background: transparent; color: var(--color-text); font-weight: 500;
    }
    /* With the mouse the ring shows only while the list is open; keyboard focus keeps its ring. */
    select:focus-visible { outline: none; }
    .select:has(select:open) select { outline: 2px solid var(--color-focus); outline-offset: 2px; }
    :host(.keyboard) select:focus-visible { outline: 2px solid var(--color-focus); outline-offset: 2px; }
    cp-icon { position: absolute; left: 0.75rem; pointer-events: none; }
    .caret { left: auto; right: 0.75rem; color: var(--color-text-subtle); }
  `,
})
export class PeriodSelectComponent {
  protected readonly period = inject(PeriodController);
  /** True while the last interaction was the keyboard (Tab), so its focus ring stays visible. */
  protected readonly keyboard = signal(false);

  protected change(event: Event): void {
    if (event.target instanceof HTMLSelectElement) {
      this.period.selectKey(event.target.value);
      // Once an option is chosen the select gives up the focus (and its ring).
      event.target.blur();
    }
  }

  protected onKey(event: KeyboardEvent): void {
    if (event.key === 'Tab') {
      this.keyboard.set(true);
    }
  }
}
