import { DOCUMENT } from '@angular/common';
import {
  ChangeDetectionStrategy,
  Component,
  DestroyRef,
  ElementRef,
  Injector,
  afterNextRender,
  inject,
  input,
  output,
  viewChild,
} from '@angular/core';
import { focusableWithin, trapTab } from './focus-trap';

let nextModalId = 0;

/**
 * Modal dialog: moves focus inside when it opens (to the element marked
 * `data-autofocus`, or the first control), keeps Tab inside, closes with Escape
 * unless `busy`, and gives the focus back to whatever opened it. Render it with
 * `@if` so each opening is a fresh instance.
 */
@Component({
  selector: 'cp-modal',
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <div class="overlay">
      <div
        #panel
        class="panel"
        role="dialog"
        aria-modal="true"
        tabindex="-1"
        [attr.aria-labelledby]="titleId"
        [attr.aria-describedby]="describedBy()"
        (keydown)="onKeydown($event)"
      >
        <h2 class="title" [id]="titleId">{{ heading() }}</h2>
        <ng-content />
      </div>
    </div>
  `,
  styles: `
    .overlay {
      position: fixed;
      inset: 0;
      z-index: 60;
      display: flex;
      align-items: center;
      justify-content: center;
      padding: var(--space-md);
      background: rgba(14, 56, 43, 0.5);
    }
    .panel {
      display: flex;
      flex-direction: column;
      gap: var(--space-md);
      width: min(32rem, 100%);
      max-height: 100%;
      overflow-y: auto;
      padding: var(--space-lg);
      border-radius: var(--radius-xl);
      background: var(--color-surface);
      box-shadow: var(--shadow-modal);
    }
    .title {
      font-size: var(--text-xl);
      font-weight: 700;
    }
  `,
})
export class ModalComponent {
  readonly heading = input.required<string>();
  /** Id of the element that explains the dialog, when there is one. */
  readonly describedBy = input<string | null>(null);
  readonly busy = input(false);
  readonly dismissed = output<void>();

  protected readonly titleId = `cp-modal-title-${nextModalId++}`;
  private readonly panel = viewChild.required<ElementRef<HTMLElement>>('panel');
  private readonly document = inject(DOCUMENT);

  constructor() {
    const opener = this.document.activeElement;
    inject(DestroyRef).onDestroy(() => {
      if (opener instanceof HTMLElement && opener.isConnected) {
        opener.focus();
      }
    });
    afterNextRender(
      () => {
        const panel = this.panel().nativeElement;
        const target = panel.querySelector<HTMLElement>('[data-autofocus]') ?? focusableWithin(panel)[0];
        (target ?? panel).focus();
      },
      { injector: inject(Injector) },
    );
  }

  protected onKeydown(event: KeyboardEvent): void {
    if (event.key === 'Escape') {
      event.stopPropagation();
      if (!this.busy()) {
        this.dismissed.emit();
      }
      return;
    }
    trapTab(event, this.panel().nativeElement, this.document.activeElement);
  }
}
