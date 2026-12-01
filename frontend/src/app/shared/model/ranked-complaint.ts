import {
  prop,
  readBoolean,
  readInt,
  readIsoDateTime,
  readObject,
  readString,
} from '../../core/graphql/decode';
import { CATEGORY_FIELDS, CategoryRef, ComplaintStatus, decodeCategory, decodeStatus } from './complaint-types';

export interface RankedComplaint {
  readonly id: string;
  readonly title: string;
  readonly status: ComplaintStatus;
  readonly anonymous: boolean;
  readonly createdAt: string;
  readonly affectedCount: number;
  readonly hasPendingReports: boolean;
  readonly category: CategoryRef;
}

export const RANKED_COMPLAINT_FIELDS = `
  id title status anonymous createdAt affectedCount hasPendingReports
  category { ${CATEGORY_FIELDS} }
`;

export function decodeRanked(value: unknown, path: string): RankedComplaint {
  const item = readObject(value, path);
  return {
    id: prop(item, 'id', path, readString),
    title: prop(item, 'title', path, readString),
    status: prop(item, 'status', path, decodeStatus),
    anonymous: prop(item, 'anonymous', path, readBoolean),
    createdAt: prop(item, 'createdAt', path, readIsoDateTime),
    affectedCount: prop(item, 'affectedCount', path, readInt),
    hasPendingReports: prop(item, 'hasPendingReports', path, readBoolean),
    category: prop(item, 'category', path, decodeCategory),
  };
}
