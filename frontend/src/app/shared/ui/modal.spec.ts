import { ChangeDetectionStrategy, Component, signal } from '@angular/core';
import { ComponentFixture, TestBed } from '@angular/core/testing';
import { ModalComponent } from './modal';

@Component({
  selector: 'cp-modal-host',
  imports: [ModalComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <button id="opener" type="button" (click)="open.set(true)">Abrir</button>
    @if (open()) {
      <cp-modal heading="Confirmar" describedBy="why" [busy]="busy()" (dismissed)="dismissals.set(dismissals() + 1)">
        <p id="why">Explicación</p>
        <input id="first" aria-label="Primero" />
        <button id="second" type="button" data-autofocus>Segundo</button>
        <button id="last" type="button">Último</button>
      </cp-modal>
    }
  `,
})
class HostComponent {
  readonly open = signal(false);
  readonly busy = signal(false);
  readonly dismissals = signal(0);
}

describe('ModalComponent', () => {
  let fixture: ComponentFixture<HostComponent>;
  let root: HTMLElement;

  beforeEach(async () => {
    fixture = TestBed.createComponent(HostComponent);
    root = fixture.nativeElement;
    await fixture.whenStable();
  });

  function element(selector: string): HTMLElement {
    const found = root.querySelector<HTMLElement>(selector);
    if (found === null) {
      throw new Error(`Missing ${selector}`);
    }
    return found;
  }

  async function openModal(): Promise<void> {
    element('#opener').focus();
    fixture.componentInstance.open.set(true);
    fixture.detectChanges();
    await fixture.whenStable();
  }

  function press(key: string, options: KeyboardEventInit = {}): KeyboardEvent {
    const event = new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true, ...options });
    (document.activeElement ?? document.body).dispatchEvent(event);
    return event;
  }

  it('is a labelled modal dialog with a description', async () => {
    await openModal();
    const dialog = element('[role="dialog"]');
    expect(dialog.getAttribute('aria-modal')).toBe('true');
    expect(dialog.getAttribute('aria-describedby')).toBe('why');
    const title = element(`#${dialog.getAttribute('aria-labelledby')}`);
    expect(title.textContent).toBe('Confirmar');
  });

  it('moves the focus to the element marked data-autofocus', async () => {
    await openModal();
    expect(document.activeElement).toBe(element('#second'));
  });

  it('keeps Tab and Shift+Tab inside the dialog', async () => {
    await openModal();
    element('#last').focus();
    expect(press('Tab').defaultPrevented).toBe(true);
    expect(document.activeElement).toBe(element('#first'));
    expect(press('Tab', { shiftKey: true }).defaultPrevented).toBe(true);
    expect(document.activeElement).toBe(element('#last'));
  });

  it('closes with Escape', async () => {
    await openModal();
    press('Escape');
    expect(fixture.componentInstance.dismissals()).toBe(1);
  });

  it('ignores Escape while busy', async () => {
    await openModal();
    fixture.componentInstance.busy.set(true);
    fixture.detectChanges();
    press('Escape');
    expect(fixture.componentInstance.dismissals()).toBe(0);
  });

  it('gives the focus back to the element that opened it', async () => {
    await openModal();
    fixture.componentInstance.open.set(false);
    fixture.detectChanges();
    await fixture.whenStable();
    expect(document.activeElement).toBe(element('#opener'));
  });
});
