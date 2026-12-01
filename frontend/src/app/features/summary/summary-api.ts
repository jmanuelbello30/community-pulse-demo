import { Injectable, inject } from '@angular/core';
import { Observable } from 'rxjs';
import { prop, readArray, readInt, readIsoDate, readObject, readString } from '../../core/graphql/decode';
import { GraphqlClient, GraphqlOperation } from '../../core/graphql/graphql-client';
import { DateRange, rangeToQueryParams } from '../../core/period/period';
import { CATEGORY_FIELDS, decodeCategory, decodeStatus } from '../../shared/model/complaint-types';
import { decodeRanked, RANKED_COMPLAINT_FIELDS } from '../../shared/model/ranked-complaint';
import { ComplaintStatsResponse } from './summary-model';

/** Ranking size of the "most supported" block. The API accepts 1 to 50. */
export const TOP_LIMIT = 5;

const COMPLAINT_STATS: GraphqlOperation = {
  name: 'ComplaintStats',
  query: `query ComplaintStats($from: ISO8601Date, $to: ISO8601Date, $topLimit: Int) {
  complaintStats(from: $from, to: $to, topLimit: $topLimit) {
    period { from to timeZone days }
    totalComplaints
    supportsSum
    byStatus { status count }
    byCategory { category { ${CATEGORY_FIELDS} } count }
    weekly { weekStart weekEnd count }
    topComplaints { ${RANKED_COMPLAINT_FIELDS} }
  }
}`,
};

export function decodeComplaintStats(data: unknown, path: string): ComplaintStatsResponse {
  const stats = readObject(readObject(data, path)['complaintStats'], `${path}.complaintStats`);
  const at = `${path}.complaintStats`;
  const period = readObject(stats['period'], `${at}.period`);
  return {
    period: {
      from: prop(period, 'from', `${at}.period`, readIsoDate),
      to: prop(period, 'to', `${at}.period`, readIsoDate),
      timeZone: prop(period, 'timeZone', `${at}.period`, readString),
      days: prop(period, 'days', `${at}.period`, readInt),
    },
    totalComplaints: prop(stats, 'totalComplaints', at, readInt),
    supportsSum: prop(stats, 'supportsSum', at, readInt),
    byStatus: prop(stats, 'byStatus', at, (value, itemPath) =>
      readArray(value, itemPath, (entry, entryPath) => {
        const row = readObject(entry, entryPath);
        return {
          status: prop(row, 'status', entryPath, decodeStatus),
          count: prop(row, 'count', entryPath, readInt),
        };
      }),
    ),
    byCategory: prop(stats, 'byCategory', at, (value, itemPath) =>
      readArray(value, itemPath, (entry, entryPath) => {
        const row = readObject(entry, entryPath);
        return {
          category: prop(row, 'category', entryPath, decodeCategory),
          count: prop(row, 'count', entryPath, readInt),
        };
      }),
    ),
    weekly: prop(stats, 'weekly', at, (value, itemPath) =>
      readArray(value, itemPath, (entry, entryPath) => {
        const row = readObject(entry, entryPath);
        return {
          weekStart: prop(row, 'weekStart', entryPath, readIsoDate),
          weekEnd: prop(row, 'weekEnd', entryPath, readIsoDate),
          count: prop(row, 'count', entryPath, readInt),
        };
      }),
    ),
    topComplaints: prop(stats, 'topComplaints', at, (value, itemPath) =>
      readArray(value, itemPath, decodeRanked),
    ),
  };
}

@Injectable()
export class SummaryApi {
  private readonly client = inject(GraphqlClient);

  fetch(range: DateRange): Observable<ComplaintStatsResponse> {
    return this.client.execute(
      COMPLAINT_STATS,
      { ...rangeToQueryParams(range), topLimit: TOP_LIMIT },
      decodeComplaintStats,
    );
  }
}
