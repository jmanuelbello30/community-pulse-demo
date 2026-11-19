import { Injectable, OnDestroy, inject, signal } from '@angular/core';
import { Observable, Subscription } from 'rxjs';
import {
  prop,
  readBoolean,
  readInt,
  readIsoDateTime,
  readNullableString,
  readObject,
  readString,
} from '../../core/graphql/decode';
import { FailureKind, describeFailure } from '../../core/graphql/failure';
import { GraphqlClient, GraphqlOperation } from '../../core/graphql/graphql-client';
import {
  CATEGORY_FIELDS,
  CategoryRef,
  ComplaintStatus,
  decodeCategory,
  decodeStatus,
} from '../../shared/model/complaint-types';

/** Author data exists only for non-anonymous complaints (null for every viewer otherwise). */
export interface ComplaintAuthor {
  readonly name: string;
  readonly unit: string | null;
}

export interface ComplaintDetail {
  readonly id: string;
  readonly title: string;
  readonly description: string;
  readonly status: ComplaintStatus;
  readonly anonymous: boolean;
  readonly supportsCount: number;
  readonly createdAt: string;
  readonly category: CategoryRef;
  readonly author: ComplaintAuthor | null;
}

const COMPLAINT: GraphqlOperation = {
  name: 'Complaint',
  query: `query Complaint($id: ID!) {
  complaint(id: $id) {
    id title description status anonymous supportsCount createdAt
    category { ${CATEGORY_FIELDS} }
    author { name unit }
  }
}`,
};

function decodeAuthor(value: unknown, path: string): ComplaintAuthor | null {
  if (value === null) {
    return null;
  }
  const author = readObject(value, path);
  return {
    name: prop(author, 'name', path, readString),
    unit: prop(author, 'unit', path, readNullableString),
  };
}

export function decodeComplaint(data: unknown, path: string): ComplaintDetail {
  const at = `${path}.complaint`;
  const complaint = readObject(readObject(data, path)['complaint'], at);
  const anonymous = prop(complaint, 'anonymous', at, readBoolean);
  const author = prop(complaint, 'author', at, decodeAuthor);
  return {
    id: prop(complaint, 'id', at, readString),
    title: prop(complaint, 'title', at, readString),
    description: prop(complaint, 'description', at, readString),
    status: prop(complaint, 'status', at, decodeStatus),
    anonymous,
    supportsCount: prop(complaint, 'supportsCount', at, readInt),
    createdAt: prop(complaint, 'createdAt', at, readIsoDateTime),
    category: prop(complaint, 'category', at, decodeCategory),
    // Defense in depth: an anonymous complaint never shows an author, whatever arrives.
    author: anonymous ? null : author,
  };
}

@Injectable()
export class ComplaintApi {
  private readonly client = inject(GraphqlClient);

  fetch(id: string): Observable<ComplaintDetail> {
    return this.client.execute(COMPLAINT, { id }, decodeComplaint);
  }
}

export type DetailState =
  | { readonly kind: 'loading' }
  | { readonly kind: 'ready'; readonly complaint: ComplaintDetail }
  | { readonly kind: 'error'; readonly failure: FailureKind };

@Injectable()
export class ComplaintDetailStore implements OnDestroy {
  private readonly api = inject(ComplaintApi);
  private subscription: Subscription | null = null;
  private requestId = 0;

  private readonly stateSignal = signal<DetailState>({ kind: 'loading' });
  readonly state = this.stateSignal.asReadonly();

  load(id: string): void {
    this.subscription?.unsubscribe();
    const requestId = ++this.requestId;
    this.stateSignal.set({ kind: 'loading' });
    this.subscription = this.api.fetch(id).subscribe({
      next: (complaint) => {
        if (requestId === this.requestId) {
          this.stateSignal.set({ kind: 'ready', complaint });
        }
      },
      error: (error: unknown) => {
        if (requestId === this.requestId) {
          this.stateSignal.set({ kind: 'error', failure: describeFailure(error) });
        }
      },
    });
  }

  ngOnDestroy(): void {
    this.requestId++;
    this.subscription?.unsubscribe();
  }
}
