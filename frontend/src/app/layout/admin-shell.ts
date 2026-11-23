import { DOCUMENT } from '@angular/common';
import { ChangeDetectionStrategy, Component, ElementRef, Injector, afterNextRender, computed, inject, signal, viewChild } from '@angular/core';
import { toSignal } from '@angular/core/rxjs-interop';
import { ActivatedRouteSnapshot, NavigationEnd, Router, RouterLink, RouterLinkActive, RouterOutlet } from '@angular/router';
import { filter, map, startWith } from 'rxjs';
import { SessionService } from '../core/auth/session.service';
import { parsePeriodParams, rangeToQueryParams } from '../core/period/period';
import { LogoMarkComponent } from '../shared/ui/brand';
import { FOCUSABLE, trapTab } from '../shared/ui/focus-trap';
import { IconComponent } from '../shared/ui/icon';

function crumbsOf(snapshot: ActivatedRouteSnapshot): readonly string[] {
  let current: ActivatedRouteSnapshot | null = snapshot;
  let crumbs: readonly string[] = [];
  while (current !== null) {
    const data: unknown = current.data['crumbs'];
    if (Array.isArray(data) && data.every((entry): entry is string => typeof entry === 'string')) {
      crumbs = data;
    }
    current = current.firstChild;
  }
  return crumbs;
}

function initialsOf(name: string): string {
  const letters = name
    .split(/\s+/)
    .filter((part) => part.length > 0)
    .slice(0, 2)
    .map((part) => part.charAt(0).toUpperCase());
  return letters.join('');
}

@Component({
  selector: 'cp-admin-shell',
  imports: [RouterOutlet, RouterLink, RouterLinkActive, IconComponent, LogoMarkComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  templateUrl: './admin-shell.html',
  styleUrl: './admin-shell.scss',
  host: { '(document:keydown.escape)': 'closeMenu()' },
})
export class AdminShell {
  private readonly session = inject(SessionService);
  private readonly router = inject(Router);
  private readonly document = inject(DOCUMENT);
  private readonly injector = inject(Injector);

  private readonly menuButton = viewChild<ElementRef<HTMLButtonElement>>('menuButton');
  private readonly sidebar = viewChild<ElementRef<HTMLElement>>('sidebar');

  protected readonly menuOpen = signal(false);
  protected readonly user = this.session.user;
  protected readonly initials = computed(() => initialsOf(this.user()?.name ?? ''));

  protected readonly crumbs = toSignal(
    this.router.events.pipe(
      filter((event) => event instanceof NavigationEnd),
      startWith(null),
      map(() => crumbsOf(this.router.routerState.snapshot.root)),
    ),
    { initialValue: [] },
  );

  /** The valid period of the current URL, so Resumen and Asamblea keep it when navigating between them. */
  protected readonly periodParams = toSignal(
    this.router.events.pipe(
      filter((event) => event instanceof NavigationEnd),
      startWith(null),
      map(() => {
        const query = this.router.parseUrl(this.router.url).queryParams;
        const from: unknown = query['from'];
        const to: unknown = query['to'];
        const parsed = parsePeriodParams(typeof from === 'string' ? from : null, typeof to === 'string' ? to : null);
        return parsed.kind === 'valid' ? rangeToQueryParams(parsed.range) : {};
      }),
    ),
    { initialValue: {} },
  );

  constructor() {
    this.router.events.pipe(filter((event) => event instanceof NavigationEnd)).subscribe(() => {
      this.menuOpen.set(false);
    });
  }

  protected openMenu(): void {
    this.menuOpen.set(true);
    // Wait for the drawer to be rendered visible before moving focus into it.
    afterNextRender(
      () => this.sidebar()?.nativeElement.querySelector<HTMLElement>(FOCUSABLE)?.focus(),
      { injector: this.injector },
    );
  }

  protected closeMenu(): void {
    if (!this.menuOpen()) {
      return;
    }
    this.menuOpen.set(false);
    // The content is inert until the next render, so focus is returned afterwards.
    afterNextRender(() => this.menuButton()?.nativeElement.focus(), { injector: this.injector });
  }

  /** Keeps Tab inside the drawer while it is open. */
  protected trapFocus(event: KeyboardEvent): void {
    const sidebar = this.sidebar()?.nativeElement;
    if (this.menuOpen() && sidebar !== undefined) {
      trapTab(event, sidebar, this.document.activeElement);
    }
  }

  protected logout(): void {
    this.session.logout();
  }
}
