import { ResponseShapeError } from '../../core/graphql/decode';
import { CalendarDate } from '../../core/period/calendar-date';
import { assemblyData, emptyAssemblyData, rankedNode } from '../../../testing/assembly-fixtures';
import { decodeAssemblyReport } from './assembly-api';
import { toAssemblyView } from './assembly-mapper';

const TODAY: CalendarDate = { year: 2026, month: 11, day: 18 };

function view(data: Record<string, unknown> = assemblyData(), today: CalendarDate = TODAY): ReturnType<typeof toAssemblyView> {
  return toAssemblyView(decodeAssemblyReport(data, 'data'), today);
}

describe('assembly report mapper', () => {
  it('computes counts and shares over the total of the period', () => {
    const result = view();
    expect(result.total).toBe(40);
    expect(result.totalShare).toBe(1);
    expect(result.statuses.map((entry) => [entry.status, entry.count, entry.share])).toEqual([
      ['NEW', 8, 0.2],
      ['IN_REVIEW', 10, 0.25],
      ['IN_PROGRESS', 12, 0.3],
      ['RESOLVED', 10, 0.25],
    ]);
  });

  it('computes the resolution rate as resolved over the total', () => {
    expect(view().resolutionRate).toBe(0.25);
  });

  it('with a zero total shows zero counts and no shares, never 100 %', () => {
    const result = view(emptyAssemblyData());
    expect(result.hasData).toBe(false);
    expect(result.total).toBe(0);
    expect(result.totalShare).toBeNull();
    expect(result.resolutionRate).toBeNull();
    expect(result.statuses.every((entry) => entry.count === 0 && entry.share === null)).toBe(true);
    expect(result.categories).toEqual([]);
    expect(result.ranking).toEqual([]);
    expect(result.rankingIsLimited).toBe(false);
  });

  it('lists every category with complaints, in the order of the backend, without a limit', () => {
    const many = Array.from({ length: 12 }, (_, index) => ({
      category: { id: String(index + 1), name: `Categoría ${index + 1}`, slug: `categoria-${index + 1}` },
      count: 12 - index,
    }));
    const result = view(assemblyData({ totalComplaints: 78, categories: [...many, ...[{ category: { id: '99', name: 'Vacía', slug: 'vacia' }, count: 0 }]] }));
    expect(result.categories).toHaveLength(12);
    expect(result.categories.map((row) => row.name).slice(0, 3)).toEqual(['Categoría 1', 'Categoría 2', 'Categoría 3']);
    expect(result.categories.some((row) => row.name === 'Vacía')).toBe(false);
  });

  it('computes the share of each category over the whole period', () => {
    const [first] = view().categories;
    expect(first).toEqual({ slug: 'ascensores', name: 'Ascensores', count: 14, share: 0.35 });
  });

  it('keeps the order and tie-break of the ranking as sent', () => {
    const result = view(
      assemblyData({
        prioritizedComplaints: [
          rankedNode('9', { affectedCount: 7 }),
          rankedNode('8', { affectedCount: 7 }),
          rankedNode('3', { affectedCount: 2 }),
        ],
      }),
    );
    expect(result.ranking.map((item) => item.id)).toEqual(['9', '8', '3']);
  });

  it('says the ranking is limited only when there are more complaints than rows', () => {
    expect(view().rankingIsLimited).toBe(true);
    expect(view(assemblyData({ totalComplaints: 2 })).rankingIsLimited).toBe(false);
  });

  it('has no author, description or notes in any ranking row', () => {
    const [row] = view().ranking;
    expect(Object.keys(row ?? {}).sort()).toEqual(
      ['affectedCount', 'anonymous', 'category', 'createdAt', 'hasPendingReports', 'id', 'status', 'title'].sort(),
    );
  });

  it('formats the exact period and the generation instant in Santiago', () => {
    const result = view();
    expect(result.periodLabel).toBe('1 nov 2026 – 18 nov 2026');
    expect(result.days).toBe(18);
    expect(result.generatedAtLabel).toBe('18 de noviembre de 2026, 18:45 h');
    expect(result.communityName).toBe('Torres del Sol');
  });

  it('uses the time zone of Santiago for the generation day, not the browser one', () => {
    const late = view(assemblyData({ generatedAt: '2026-11-19T02:30:00Z' }));
    expect(late.generatedAtLabel).toBe('18 de noviembre de 2026, 23:30 h');
  });

  it('flags a period that includes today, and one that does not', () => {
    expect(view().includesToday).toBe(true);
    expect(view(assemblyData(), { year: 2026, month: 11, day: 19 }).includesToday).toBe(false);
    expect(view(assemblyData(), { year: 2026, month: 10, day: 31 }).includesToday).toBe(false);
  });
});

describe('assembly report decoding', () => {
  it.each([undefined, null, 'true'])('rejects an invalid pending report flag (%s)', (hasPendingReports) => {
    const data = assemblyData({ prioritizedComplaints: [rankedNode('1', { hasPendingReports })] });
    expect(() => decodeAssemblyReport(data, 'data')).toThrow(ResponseShapeError);
  });

  it('rejects an unknown status', () => {
    const data = assemblyData({ statusTotals: [{ status: 'ARCHIVED', count: 1 }] });
    expect(() => decodeAssemblyReport(data, 'data')).toThrow(ResponseShapeError);
  });

  it('rejects a missing community', () => {
    expect(() => decodeAssemblyReport(assemblyData({ community: null }), 'data')).toThrow(ResponseShapeError);
  });

  it('rejects an unreadable generation instant', () => {
    expect(() => decodeAssemblyReport(assemblyData({ generatedAt: 'ayer' }), 'data')).toThrow(ResponseShapeError);
  });
});
