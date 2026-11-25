import { Injectable, inject } from '@angular/core';
import { Observable } from 'rxjs';
import {
  Decoder,
  nullable,
  prop,
  readArray,
  readBoolean,
  readInt,
  readIsoDateTime,
  readObject,
  readString,
} from '../../core/graphql/decode';
import { GraphqlClient, GraphqlOperation } from '../../core/graphql/graphql-client';
import {
  CATEGORY_FIELDS,
  CategoryRef,
  ComplaintStatus,
  decodeCategory,
  decodeStatus,
} from '../../shared/model/complaint-types';

export type ResidentCategory = CategoryRef;

export interface ResidentCard {
  readonly id: string;
  readonly title: string;
  readonly description: string;
  readonly status: ComplaintStatus;
  readonly anonymous: boolean;
  readonly supportsCount: number;
  readonly createdAt: string;
  readonly category: ResidentCategory;
  readonly author: { readonly name: string; readonly unit: string | null } | null;
}

export interface ResidentDetail extends ResidentCard {
  readonly viewerHasSupported: boolean;
}

export interface ResidentPage {
  readonly nodes: readonly ResidentCard[];
  readonly pageInfo: {
    readonly startCursor: string | null;
    readonly endCursor: string | null;
    readonly hasNextPage: boolean;
    readonly hasPreviousPage: boolean;
  };
}

type MutationComplaint = Pick<ResidentDetail, 'id' | 'supportsCount' | 'viewerHasSupported'>;

const CARD_FIELDS = `id title description status anonymous supportsCount createdAt
    category { ${CATEGORY_FIELDS} }
    author { name unit }`;
const PAGE_FIELDS = `nodes { ${CARD_FIELDS} }
    pageInfo { startCursor endCursor hasNextPage hasPreviousPage }`;
const MUTATION_FIELDS = 'complaint { id supportsCount viewerHasSupported }';

const CATEGORIES: GraphqlOperation = {
  name: 'ResidentCategories',
  query: `query ResidentCategories { categories { ${CATEGORY_FIELDS} } }`,
};

const LIST: GraphqlOperation = {
  name: 'ResidentComplaints',
  query: `query ResidentComplaints($categoryId: ID, $status: ComplaintStatus,
    $first: Int, $after: String, $last: Int, $before: String) {
    complaints(categoryId: $categoryId, status: $status, first: $first, after: $after,
        last: $last, before: $before) { ${PAGE_FIELDS} }
  }`,
};

const DETAIL: GraphqlOperation = {
  name: 'ResidentComplaintDetail',
  query: `query ResidentComplaintDetail($id: ID!) {
    complaint(id: $id) { ${CARD_FIELDS} viewerHasSupported }
  }`,
};

const SUPPORT: GraphqlOperation = {
  name: 'SupportComplaint',
  query: `mutation SupportComplaint($complaintId: ID!) {
    supportComplaint(complaintId: $complaintId) { ${MUTATION_FIELDS} }
  }`,
};

const SUGGEST: GraphqlOperation = {
  name: 'SuggestedCategory',
  query: `query SuggestedCategory($text: String!) {
    suggestedCategory(text: $text) { ${CATEGORY_FIELDS} }
  }`,
};

const SIMILAR: GraphqlOperation = {
  name: 'SimilarComplaints',
  query: `query SimilarComplaints($text: String!, $after: String) {
    similarComplaints(text: $text, after: $after) { ${PAGE_FIELDS} }
  }`,
};

const CREATE: GraphqlOperation = {
  name: 'CreateComplaint',
  query: `mutation CreateComplaint($title: String!, $description: String!, $categoryId: ID!, $anonymous: Boolean!) {
    createComplaint(title: $title, description: $description, categoryId: $categoryId, anonymous: $anonymous) {
      ${MUTATION_FIELDS}
    }
  }`,
};

function decodeAuthor(value: unknown, path: string): NonNullable<ResidentCard['author']> {
  const author = readObject(value, path);
  return {
    name: prop(author, 'name', path, readString),
    unit: prop(author, 'unit', path, nullable(readString)),
  };
}

function decodeCard(value: unknown, path: string): ResidentCard {
  const card = readObject(value, path);
  const anonymous = prop(card, 'anonymous', path, readBoolean);
  const author = prop(card, 'author', path, nullable(decodeAuthor));
  return {
    id: prop(card, 'id', path, readString),
    title: prop(card, 'title', path, readString),
    description: prop(card, 'description', path, readString),
    status: prop(card, 'status', path, decodeStatus),
    anonymous,
    supportsCount: prop(card, 'supportsCount', path, readInt),
    createdAt: prop(card, 'createdAt', path, readIsoDateTime),
    category: prop(card, 'category', path, decodeCategory),
    author: anonymous ? null : author,
  };
}

function decodeDetail(value: unknown, path: string): ResidentDetail {
  const complaint = readObject(value, path);
  return {
    ...decodeCard(complaint, path),
    viewerHasSupported: prop(complaint, 'viewerHasSupported', path, readBoolean),
  };
}

function decodePageInfo(value: unknown, path: string): ResidentPage['pageInfo'] {
  const info = readObject(value, path);
  return {
    startCursor: prop(info, 'startCursor', path, nullable(readString)),
    endCursor: prop(info, 'endCursor', path, nullable(readString)),
    hasNextPage: prop(info, 'hasNextPage', path, readBoolean),
    hasPreviousPage: prop(info, 'hasPreviousPage', path, readBoolean),
  };
}

function decodePage(value: unknown, path: string): ResidentPage {
  const connection = readObject(value, path);
  return {
    nodes: prop(connection, 'nodes', path, (nodes, at) => readArray(nodes, at, decodeCard)),
    pageInfo: prop(connection, 'pageInfo', path, decodePageInfo),
  };
}

function decodeField<T>(key: string, decoder: Decoder<T>): Decoder<T> {
  return (value, path) => prop(readObject(value, path), key, path, decoder);
}

const decodeMutation = decodeField('complaint', (value, path): MutationComplaint => {
  const complaint = readObject(value, path);
  return {
    id: prop(complaint, 'id', path, readString),
    supportsCount: prop(complaint, 'supportsCount', path, readInt),
    viewerHasSupported: prop(complaint, 'viewerHasSupported', path, readBoolean),
  };
});

@Injectable({ providedIn: 'root' })
export class ResidentApi {
  private readonly client = inject(GraphqlClient);

  categories(): Observable<ResidentCategory[]> {
    return this.client.execute(CATEGORIES, {}, decodeField('categories', (value, path) =>
      readArray(value, path, decodeCategory)));
  }

  list(params: {
    categoryId?: string;
    status?: ComplaintStatus;
    first?: number;
    after?: string;
    last?: number;
    before?: string;
  }): Observable<ResidentPage> {
    return this.client.execute(LIST, params, decodeField('complaints', decodePage));
  }

  detail(id: string): Observable<ResidentDetail> {
    return this.client.execute(DETAIL, { id }, decodeField('complaint', decodeDetail));
  }

  support(id: string): Observable<MutationComplaint> {
    return this.client.execute(SUPPORT, { complaintId: id }, decodeField('supportComplaint', decodeMutation));
  }

  suggest(text: string): Observable<ResidentCategory | null> {
    return this.client.execute(SUGGEST, { text }, decodeField('suggestedCategory', nullable(decodeCategory)));
  }

  similar(text: string, after?: string): Observable<ResidentPage> {
    return this.client.execute(SIMILAR, { text, ...(after === undefined ? {} : { after }) },
      decodeField('similarComplaints', decodePage));
  }

  create(input: {
    title: string;
    description: string;
    categoryId: string;
    anonymous: boolean;
  }): Observable<MutationComplaint> {
    return this.client.execute(CREATE, input, decodeField('createComplaint', decodeMutation));
  }
}
