import { ChangeDetectionStrategy, Component, ElementRef, Injector, afterNextRender, effect, inject, untracked, viewChild } from '@angular/core';
import { toSignal } from '@angular/core/rxjs-interop';
import { ActivatedRoute, Router, RouterLink } from '@angular/router';
import { map } from 'rxjs';
import { formatInstantDate } from '../../core/period/calendar-date';
import { CategoryChipComponent, StatusChipComponent, SupportsChipComponent } from '../../shared/ui/chips';
import { IconComponent } from '../../shared/ui/icon';
import { StateMessageComponent } from '../../shared/ui/state-message';
import { ComplaintApi, ComplaintDetail, ComplaintDetailStore } from './complaint-detail';

@Component({
  selector: 'cp-complaint-detail-page',
  imports: [
    RouterLink,
    IconComponent,
    StateMessageComponent,
    CategoryChipComponent,
    StatusChipComponent,
    SupportsChipComponent,
  ],
  providers: [ComplaintApi, ComplaintDetailStore],
  changeDetection: ChangeDetectionStrategy.OnPush,
  templateUrl: './complaint-detail-page.html',
  styleUrl: './complaint-detail-page.scss',
})
export class ComplaintDetailPage {
  protected readonly store = inject(ComplaintDetailStore);
  private readonly route = inject(ActivatedRoute);
  /** The current URL travels to the management screen so it can offer the way back (with the period). */
  protected readonly router = inject(Router);
  private readonly injector = inject(Injector);
  private readonly heading = viewChild<ElementRef<HTMLElement>>('heading');

  private readonly id = toSignal(this.route.paramMap.pipe(map((params) => params.get('id') ?? '')), {
    initialValue: '',
  });

  constructor() {
    effect(() => {
      const id = this.id();
      untracked(() => this.store.load(id));
    });

    // Move focus to the heading once the complaint (or the error) is shown.
    effect(() => {
      if (this.store.state().kind !== 'loading') {
        untracked(() =>
          afterNextRender(() => this.heading()?.nativeElement.focus(), { injector: this.injector }),
        );
      }
    });
  }

  protected reload(): void {
    this.store.load(this.id());
  }

  protected date(complaint: ComplaintDetail): string {
    return formatInstantDate(complaint.createdAt);
  }
}
