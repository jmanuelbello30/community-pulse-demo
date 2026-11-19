import { prop, readLiteral, readObject, readString } from '../../core/graphql/decode';

// Concepts shared by the summary and the complaint detail (same GraphQL types).

export const COMPLAINT_STATUSES = ['NEW', 'IN_REVIEW', 'IN_PROGRESS', 'RESOLVED'] as const;
export type ComplaintStatus = (typeof COMPLAINT_STATUSES)[number];

export interface CategoryRef {
  readonly id: string;
  readonly name: string;
  readonly slug: string;
}

export function decodeStatus(value: unknown, path: string): ComplaintStatus {
  return readLiteral(value, path, COMPLAINT_STATUSES);
}

export function decodeCategory(value: unknown, path: string): CategoryRef {
  const category = readObject(value, path);
  return {
    id: prop(category, 'id', path, readString),
    name: prop(category, 'name', path, readString),
    slug: prop(category, 'slug', path, readString),
  };
}

export const CATEGORY_FIELDS = 'id name slug';
