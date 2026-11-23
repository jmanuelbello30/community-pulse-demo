import { Injectable, inject } from '@angular/core';
import { Observable } from 'rxjs';
import {
  prop,
  readArray,
  readInt,
  readIsoDate,
  readIsoDateTime,
  readObject,
  readString,
} from '../../core/graphql/decode';
import { GraphqlClient, GraphqlOperation } from '../../core/graphql/graphql-client';
import { DateRange, rangeToQueryParams } from '../../core/period/period';
import { CATEGORY_FIELDS, decodeCategory, decodeStatus } from '../../shared/model/complaint-types';
import { decodeRanked } from '../summary/summary-api';
import { AssemblyReportResponse } from './assembly-model';

/** Rows of the "most supported" table. The API accepts 1 to 50. */
export const REPORT_TOP_LIMIT = 10;

const ASSEMBLY_REPORT: GraphqlOperation = {
  name: 'AssemblyReport',
  query: `query AssemblyReport($from: ISO8601Date, $to: ISO8601Date, $topLimit: Int) {
  assemblyReport(from: $from, to: $to, topLimit: $topLimit) {
    community { id name }
    period { from to timeZone days }
    generatedAt
    totalComplaints
    statusTotals { status count }
    categories { category { ${CATEGORY_FIELDS} } count }
    prioritizedComplaints {
      id title status anonymous createdAt affectedCount
      category { ${CATEGORY_FIELDS} }
    }
  }
}`,
};

export function decodeAssemblyReport(data: unknown, path: string): AssemblyReportResponse {
  const at = `${path}.assemblyReport`;
  const report = readObject(readObject(data, path)['assemblyReport'], at);
  const community = readObject(report['community'], `${at}.community`);
  const period = readObject(report['period'], `${at}.period`);
  return {
    community: {
      id: prop(community, 'id', `${at}.community`, readString),
      name: prop(community, 'name', `${at}.community`, readString),
    },
    period: {
      from: prop(period, 'from', `${at}.period`, readIsoDate),
      to: prop(period, 'to', `${at}.period`, readIsoDate),
      timeZone: prop(period, 'timeZone', `${at}.period`, readString),
      days: prop(period, 'days', `${at}.period`, readInt),
    },
    generatedAt: prop(report, 'generatedAt', at, readIsoDateTime),
    totalComplaints: prop(report, 'totalComplaints', at, readInt),
    statusTotals: prop(report, 'statusTotals', at, (value, listPath) =>
      readArray(value, listPath, (entry, entryPath) => {
        const row = readObject(entry, entryPath);
        return {
          status: prop(row, 'status', entryPath, decodeStatus),
          count: prop(row, 'count', entryPath, readInt),
        };
      }),
    ),
    categories: prop(report, 'categories', at, (value, listPath) =>
      readArray(value, listPath, (entry, entryPath) => {
        const row = readObject(entry, entryPath);
        return {
          category: prop(row, 'category', entryPath, decodeCategory),
          count: prop(row, 'count', entryPath, readInt),
        };
      }),
    ),
    prioritizedComplaints: prop(report, 'prioritizedComplaints', at, (value, listPath) =>
      readArray(value, listPath, decodeRanked),
    ),
  };
}

@Injectable()
export class AssemblyApi {
  private readonly client = inject(GraphqlClient);

  fetch(range: DateRange): Observable<AssemblyReportResponse> {
    return this.client.execute(
      ASSEMBLY_REPORT,
      { ...rangeToQueryParams(range), topLimit: REPORT_TOP_LIMIT },
      decodeAssemblyReport,
    );
  }
}
