import {
  ChangeDetectionStrategy,
  Component,
  DestroyRef,
  ElementRef,
  Injector,
  afterNextRender,
  computed,
  inject,
  signal,
  viewChild,
} from '@angular/core';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { FormControl, FormGroup, ReactiveFormsModule, Validators } from '@angular/forms';
import { Router, RouterLink } from '@angular/router';
import { ObservedValueOf, Subscription, defaultIfEmpty, take, timer } from 'rxjs';
import { SessionIdentity } from '../../core/auth/session-identity';
import { GraphqlOperationError } from '../../core/graphql/errors';
import { formatLongInstant } from '../../core/period/calendar-date';
import {
  CategoryChipComponent,
  ReportedComplaintChipComponent,
  StatusChipComponent,
  SupportsChipComponent,
} from '../../shared/ui/chips';
import { IconComponent } from '../../shared/ui/icon';
import { ModalComponent } from '../../shared/ui/modal';
import { ResidentApi, ResidentReportSnapshot } from './resident-api';
import { ResidentComplaintDetail, ResidentSupportSnapshot } from './resident-detail';
import { ResidentPublicationToast } from './resident-publication-toast';
import { ResidentSanction } from './resident-sanction';

type Catalog = ObservedValueOf<ReturnType<ResidentApi['categories']>>;
type SimilarPage = ObservedValueOf<ReturnType<ResidentApi['similar']>>;
type Field = 'title' | 'description' | 'categoryId';
type FieldErrors = Partial<Record<Field, readonly string[]>>;
type LoadState = 'idle' | 'loading' | 'ready' | 'error';
type Publication = 'idle' | 'sending' | 'uncertain' | 'published';

const FIELD_NAMES = ['title', 'description', 'categoryId'] as const;
const LIST_URL = '/residente/reclamos';
function readableTime(value: string | undefined): string | null {
  const instant = value ? formatLongInstant(value) : '';
  return instant ? `${instant} (hora de Santiago)` : null;
}

function textControl(max: number): FormControl<string> {
  return new FormControl('', {
    nonNullable: true,
    validators: (control) => {
      const value = control.value;
      if (typeof value !== 'string' || !value.trim()) return { required: true };
      return [...value.trim()].length > max ? { too_long: true } : null;
    },
  });
}

@Component({
  selector: 'cp-resident-publish',
  imports: [
    ReactiveFormsModule,
    RouterLink,
    IconComponent,
    CategoryChipComponent,
    ReportedComplaintChipComponent,
    StatusChipComponent,
    SupportsChipComponent,
    ModalComponent,
    ResidentComplaintDetail,
  ],
  changeDetection: ChangeDetectionStrategy.OnPush,
  templateUrl: './resident-publish.html',
  styleUrl: './resident-publish.scss',
})
export class ResidentPublishPage {
  private readonly api = inject(ResidentApi);
  private readonly router = inject(Router);
  private readonly destroyRef = inject(DestroyRef);
  private readonly injector = inject(Injector);
  private readonly sanction = inject(ResidentSanction);
  private readonly toast = inject(ResidentPublicationToast);
  private readonly identity = inject(SessionIdentity);
  private readonly epoch = this.identity.epoch;

  protected readonly listUrl = LIST_URL;
  protected readonly titleMax = 150;
  protected readonly descriptionMax = 2000;
  protected readonly form = new FormGroup({
    title: textControl(this.titleMax),
    description: textControl(this.descriptionMax),
    categoryId: new FormControl('', { nonNullable: true, validators: Validators.required }),
    anonymous: new FormControl(false, { nonNullable: true }),
  });

  protected readonly categories = signal<Catalog>([]);
  protected readonly catalogState = signal<LoadState>('idle');
  private readonly suggestion = signal<Catalog[number] | null>(null);
  private readonly selectedCategory = signal('');
  protected readonly actionableSuggestion = computed(() => {
    const suggestion = this.suggestion();
    return suggestion && suggestion.id !== this.selectedCategory()
      ? this.categories().find(({ id }) => id === suggestion.id)
      : undefined;
  });
  protected readonly matches = signal<SimilarPage['nodes']>([]);
  protected readonly matchState = signal<LoadState>('idle');
  protected readonly nextCursor = signal<string | null>(null);
  protected readonly reviewId = signal<string | null>(null);
  protected readonly reviewHeading = computed(() => {
    const match = this.matches().find(({ id }) => id === this.reviewId());
    return match?.status === 'RESOLVED' || match?.viewerIsAuthor || match?.viewerHasSupported
      ? 'Detalle del reclamo'
      : 'Revisar para apoyar';
  });
  protected readonly reviewBusy = signal(false);
  private readonly reviewModal = viewChild('reviewModal', { read: ElementRef<HTMLElement> });
  private readonly reviewDetail = viewChild(ResidentComplaintDetail);
  private reviewLookup: Subscription | null = null;
  private readonly supportRefreshes = new Map<string, Subscription>();
  private inertBackground: HTMLElement[] = [];
  private lookup = new Subscription();
  private lookupText = '';

  protected readonly publication = signal<Publication>('idle');
  protected readonly publishedId = signal<string | null>(null);
  protected readonly blocked = this.sanction.blocked;
  protected readonly publicationError = signal<string | null>(null);
  private readonly serverFieldErrors = signal<FieldErrors>({});

  constructor() {
    for (const field of FIELD_NAMES) {
      this.form.controls[field].valueChanges.pipe(takeUntilDestroyed()).subscribe(() => {
        this.serverFieldErrors.update((errors) => ({ ...errors, [field]: undefined }));
        if (field === 'categoryId') this.selectedCategory.set(this.form.controls.categoryId.value);
        else this.scheduleLookup();
      });
    }
    this.destroyRef.onDestroy(() => {
      this.lookup.unsubscribe();
      this.releaseBackground();
    });
    this.loadCategories();
  }

  protected loadCategories(): void {
    if (this.catalogState() === 'loading' || this.identity.epoch !== this.epoch) return;
    this.catalogState.set('loading');
    this.api
      .categories()
      .pipe(takeUntilDestroyed(this.destroyRef))
      .subscribe({
        next: (categories) => {
          if (this.identity.epoch !== this.epoch) return;
          this.categories.set(categories);
          this.catalogState.set('ready');
        },
        error: () => {
          if (this.identity.epoch === this.epoch) this.catalogState.set('error');
        },
      });
  }

  protected useSuggestion(select: HTMLSelectElement): void {
    const suggestion = this.actionableSuggestion();
    if (suggestion) {
      this.form.controls.categoryId.setValue(suggestion.id);
      select.focus();
    }
  }

  protected loadMore(): void {
    const cursor = this.nextCursor();
    if (cursor !== null && this.matchState() !== 'loading') this.fetchSimilar(cursor);
  }

  protected retrySimilar(): void {
    if (this.matchState() === 'error') this.fetchSimilar(this.nextCursor() ?? undefined);
  }

  protected openReview(id: string, opener: HTMLButtonElement): void {
    if (this.reviewId() !== null || this.publication() === 'sending') return;
    opener.focus();
    this.reviewLookup = this.lookup;
    this.reviewId.set(id);
    afterNextRender(
      {
        read: () => {
          // Leave the dialog's ancestors interactive, but isolate every background branch.
          for (
            let node = this.reviewModal()?.nativeElement;
            node?.parentElement;
            node = node.parentElement
          ) {
            for (const sibling of node.parentElement.children) {
              if (
                sibling !== node &&
                sibling instanceof HTMLElement &&
                !sibling.hasAttribute('inert')
              ) {
                sibling.setAttribute('inert', '');
                this.inertBackground.push(sibling);
              }
            }
            if (node.parentElement === node.ownerDocument.body) break;
          }
        },
      },
      { injector: this.injector },
    );
  }

  protected closeReview(): void {
    if (this.reviewBusy()) return;
    const id = this.reviewId();
    const refresh =
      id !== null && this.reviewLookup === this.lookup && this.reviewDetail()?.supportUncertain();
    this.releaseBackground();
    this.reviewId.set(null);
    this.reviewLookup = null;
    if (refresh) this.refreshSupport(id);
  }

  protected updateReviewedSupport(support: ResidentSupportSnapshot): void {
    if (
      this.reviewId() !== support.id ||
      this.reviewLookup !== this.lookup ||
      this.identity.epoch !== this.epoch
    )
      return;
    this.supportRefreshes.get(support.id)?.unsubscribe();
    this.patchSupport(support);
  }

  protected updateReviewedReport({ id, hasPendingReports, viewerHasReported }: ResidentReportSnapshot): void {
    if (this.reviewId() !== id || this.reviewLookup !== this.lookup || this.identity.epoch !== this.epoch) return;
    this.matches.update((matches) => matches.map((match) =>
      match.id === id && (match.hasPendingReports !== hasPendingReports || match.viewerHasReported !== viewerHasReported)
        ? { ...match, hasPendingReports, viewerHasReported }
        : match,
    ));
  }

  protected markReviewedResolved(id: string): void {
    if (this.reviewId() !== id || this.reviewLookup !== this.lookup || this.identity.epoch !== this.epoch) return;
    this.matches.update((matches) => matches.map((match) =>
      match.id === id && match.status !== 'RESOLVED' ? { ...match, status: 'RESOLVED' } : match,
    ));
  }

  private refreshSupport(id: string): void {
    if (this.identity.epoch !== this.epoch) return;
    // A newer refresh or trusted dialog update supersedes this read for this card only.
    this.supportRefreshes.get(id)?.unsubscribe();
    const refresh = this.api
      .detail(id)
      .pipe(take(1))
      .subscribe({
        next: (complaint) => {
          if (complaint.id === id && this.identity.epoch === this.epoch)
            this.patchSupport(complaint);
        },
        error: () => undefined, // No trusted replacement; keep the last known values.
      });
    if (refresh.closed) return;
    this.supportRefreshes.set(id, refresh);
    refresh.add(() => this.supportRefreshes.delete(id));
    this.lookup.add(refresh);
  }

  private patchSupport({ id, supportsCount, viewerHasSupported, viewerIsAuthor }: ResidentSupportSnapshot): void {
    this.matches.update((matches) =>
      matches.map((match) =>
        match.id === id ? { ...match, supportsCount, viewerHasSupported, viewerIsAuthor } : match,
      ),
    );
  }

  protected fieldErrors(field: Field): readonly string[] {
    const control = this.form.controls[field];
    const server = this.serverFieldErrors()[field];
    if (server?.length) return server.map((reason) => this.fieldMessage(field, reason));
    if (!control.touched) return [];
    if (control.hasError('required')) return [this.fieldMessage(field, 'blank')];
    if (control.hasError('too_long')) return [this.fieldMessage(field, 'too_long')];
    return [];
  }

  protected submit(formElement: HTMLFormElement): void {
    if (
      this.publication() !== 'idle' ||
      this.blocked() ||
      this.reviewId() !== null ||
      this.identity.epoch !== this.epoch
    )
      return;
    this.form.markAllAsTouched();
    const invalid = FIELD_NAMES.find((field) => this.fieldErrors(field).length > 0);
    if (invalid) {
      const input = formElement.elements.namedItem(invalid);
      if (input instanceof HTMLElement) input.focus();
      return;
    }

    const draft = this.form.getRawValue();
    if (!this.categories().some(({ id }) => id === draft.categoryId)) return;
    this.publicationError.set(null);
    this.publication.set('sending');
    this.api
      .create({
        ...draft,
        title: draft.title.trim(),
        description: draft.description.trim(),
      })
      .pipe(take(1), defaultIfEmpty(null), takeUntilDestroyed(this.destroyRef))
      .subscribe({
        next: (id) => {
          if (this.identity.epoch !== this.epoch) return;
          if (!id?.trim()) {
            this.markUncertain();
            return;
          }
          this.publishedId.set(id);
          this.publication.set('published');
          this.toast.expectArrival(this.epoch, this.router.serializeUrl(this.router.createUrlTree([LIST_URL, id])));
          // Keep the confirmed result and its link if navigation cannot complete.
          void this.router.navigate([LIST_URL, id]).catch(() => undefined);
        },
        error: (error: unknown) => {
          if (this.identity.epoch === this.epoch) this.handlePublicationError(error);
        },
      });
  }

  private scheduleLookup(): void {
    this.lookup.unsubscribe();
    this.lookup = new Subscription();
    this.suggestion.set(null);
    this.matches.set([]);
    this.nextCursor.set(null);
    const { title, description } = this.form.getRawValue();
    const text = [title.trim(), description.trim()].filter(Boolean).join('\n');
    this.lookupText = text;
    if (!text || [...text].length > 2200) {
      this.matchState.set('idle');
      return;
    }

    this.matchState.set('loading');
    this.lookup.add(
      timer(350).subscribe(() => {
        if (this.identity.epoch !== this.epoch) return;
        this.lookup.add(
          this.api.suggest(text).subscribe({
            next: (suggestion) => this.suggestion.set(suggestion),
            error: () => this.suggestion.set(null),
          }),
        );
        this.fetchSimilar();
      }),
    );
  }

  private fetchSimilar(after?: string): void {
    if (this.identity.epoch !== this.epoch) return;
    this.matchState.set('loading');
    this.lookup.add(
      this.api.similar(this.lookupText, after).subscribe({
        next: ({ nodes, pageInfo }) => {
          this.matches.update((previous) => [
            ...previous,
            ...nodes.filter(({ id }) => !previous.some((node) => node.id === id)),
          ]);
          this.nextCursor.set(pageInfo.hasNextPage ? (pageInfo.endCursor ?? null) : null);
          this.matchState.set('ready');
        },
        error: () => this.matchState.set('error'),
      }),
    );
  }

  private handlePublicationError(error: unknown): void {
    this.sanction.observeError(error);
    if (error instanceof GraphqlOperationError) {
      switch (error.code) {
        case 'VALIDATION_ERROR':
        case 'INAPPROPRIATE_LANGUAGE': {
          const details = error.details;
          this.serverFieldErrors.set({
            title: details?.['title'],
            description: details?.['description'],
            categoryId: details?.['categoryId'],
          });
          const until = readableTime(error.metadata?.endsAt);
          this.publicationError.set(
            error.code === 'VALIDATION_ERROR'
              ? 'Revisa los datos del reclamo antes de volver a publicar.'
              : 'El reclamo no se publicó por contener lenguaje inapropiado.' +
                  (until
                    ? ` No podrás publicar ni apoyar reclamos hasta el ${until}.`
                    : ' Revisa el texto indicado.'),
          );
          break;
        }
        case 'USER_SANCTIONED': {
          const until = readableTime(error.metadata?.endsAt);
          this.publicationError.set(
            'Tu cuenta tiene una sanción temporal. No puedes publicar ni apoyar reclamos' +
              (until ? ` hasta el ${until}.` : ' mientras esté activa.'),
          );
          break;
        }
        case 'DAILY_LIMIT_REACHED': {
          const until = readableTime(error.metadata?.resetsAt);
          const limit = error.metadata?.limit;
          this.publicationError.set(
            `Alcanzaste el límite diario${limit ? ` de ${limit} reclamos` : ''}. ` +
              (until
                ? `Podrás publicar de nuevo desde el ${until}.`
                : 'Podrás publicar de nuevo mañana.'),
          );
          break;
        }
        case 'FORBIDDEN':
          this.publicationError.set('Tu cuenta no tiene permiso para publicar reclamos.');
          break;
        case 'UNAUTHENTICATED':
          this.publicationError.set('Debes iniciar sesión para publicar un reclamo.');
          break;
        default:
          this.markUncertain();
          return;
      }
      this.publication.set('idle');
      return;
    }
    this.markUncertain();
  }

  private markUncertain(): void {
    this.publication.set('uncertain');
    this.publicationError.set(
      'No pudimos confirmar si tu reclamo se publicó. Revisa la lista antes de volver a publicarlo para evitar duplicados.',
    );
  }

  private fieldMessage(field: Field, reason: string): string {
    switch (reason) {
      case 'blank':
        if (field === 'title') return 'Escribe un título.';
        if (field === 'description') return 'Escribe una descripción.';
        return 'Selecciona una categoría.';
      case 'too_long':
        return `Usa como máximo ${field === 'title' ? this.titleMax : this.descriptionMax} caracteres.`;
      case 'not_found':
        return 'La categoría ya no está disponible. Selecciona otra.';
      case 'inappropriate_language':
        return 'Revisa el lenguaje de este campo.';
      default:
        return 'Revisa el valor de este campo.';
    }
  }

  private releaseBackground(): void {
    for (const element of this.inertBackground) element.removeAttribute('inert');
    this.inertBackground = [];
  }
}
