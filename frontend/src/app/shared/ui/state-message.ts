import { ChangeDetectionStrategy, Component, input, output } from '@angular/core';
import { IconComponent, IconName } from './icon';

/** Same pattern for empty and error states: icon, title, explanation and an optional action. */
@Component({
  selector: 'cp-state-message',
  imports: [IconComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <div class="state" [attr.role]="tone() === 'error' ? 'alert' : 'status'">
      <span class="badge" [class.error]="tone() === 'error'"><cp-icon [name]="icon()" /></span>
      <h2 class="title">{{ title() }}</h2>
      <p class="text">{{ text() }}</p>
      @if (actionLabel(); as label) {
        <button type="button" class="action" (click)="action.emit()">
          @if (actionIcon(); as icon) {
            <cp-icon [name]="icon" />
          }
          {{ label }}
        </button>
      }
    </div>
  `,
  styles: `
    .state {
      display: flex;
      flex-direction: column;
      align-items: center;
      gap: var(--space-sm);
      padding: var(--space-xl) var(--space-md);
      text-align: center;
      background: var(--color-surface);
      border: 1px solid var(--color-border);
      border-radius: var(--radius-lg);
    }
    .badge {
      display: inline-flex;
      padding: 0.75rem;
      border-radius: var(--radius-full);
      background: var(--color-mint);
      color: var(--color-primary-strong);
      --icon-size: 1.5rem;
    }
    .badge.error {
      background: var(--color-warning-bg);
      color: var(--color-warning-text);
    }
    .title {
      font-size: var(--text-xl);
    }
    .text {
      max-width: 34rem;
      color: var(--color-text-muted);
    }
    .action {
      display: inline-flex;
      align-items: center;
      gap: var(--space-sm);
      min-height: var(--control-height);
      margin-top: var(--space-sm);
      padding: 0 var(--space-md);
      border: 1px solid var(--color-border-strong);
      border-radius: var(--radius-md);
      background: var(--color-surface);
      font-weight: 600;
    }
    .action:hover {
      background: var(--color-canvas);
    }
  `,
})
export class StateMessageComponent {
  readonly icon = input<IconName>('inbox');
  readonly title = input.required<string>();
  readonly text = input.required<string>();
  readonly tone = input<'neutral' | 'error'>('neutral');
  readonly actionLabel = input<string | null>(null);
  readonly actionIcon = input<IconName | null>(null);
  readonly action = output<void>();
}
