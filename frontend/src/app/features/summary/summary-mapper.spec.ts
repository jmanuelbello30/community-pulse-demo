import { ComplaintStatus } from '../../shared/model/complaint-types';
import { formatWeekLabel, toSummaryView } from './summary-mapper';
import { ComplaintStatsResponse } from './summary-model';

function category(slug: string, name: string): { id: string; name: string; slug: string } {
  return { id: slug, name, slug };
}

function stats(overrides: Partial<ComplaintStatsResponse> = {}): ComplaintStatsResponse {
  const byStatus: { status: ComplaintStatus; count: number }[] = [
    { status: 'NEW', count: 8 },
    { status: 'IN_REVIEW', count: 10 },
    { status: 'IN_PROGRESS', count: 12 },
    { status: 'RESOLVED', count: 10 },
  ];
  return {
    period: { from: '2026-11-01', to: '2026-11-18', timeZone: 'America/Santiago', days: 18 },
    totalComplaints: 40,
    supportsSum: 321,
    byStatus,
    byCategory: [
      { category: category('ascensores', 'Ascensores'), count: 14 },
      { category: category('agua', 'Agua'), count: 11 },
      { category: category('luz', 'Luz'), count: 9 },
      { category: category('ruido', 'Ruido'), count: 4 },
      { category: category('otros', 'Otros'), count: 2 },
      { category: category('limpieza', 'Limpieza'), count: 0 },
    ],
    weekly: [
      { weekStart: '2026-11-01', weekEnd: '2026-11-01', count: 3 },
      { weekStart: '2026-11-02', weekEnd: '2026-11-08', count: 20 },
      { weekStart: '2026-11-09', weekEnd: '2026-11-15', count: 14 },
      { weekStart: '2026-11-16', weekEnd: '2026-11-18', count: 3 },
    ],
    topComplaints: [],
    ...overrides,
  };
}

describe('summary mapper', () => {
  it('adds in review and in progress as "en gestión" and keeps the breakdown', () => {
    const view = toSummaryView(stats(), 'periodo');
    expect(view.inManagement).toMatchObject({ count: 22, inReview: 10, inProgress: 12 });
    expect(view.inManagement.share).toBeCloseTo(0.55);
  });

  it('computes pending share and the resolution rate over the period total', () => {
    const view = toSummaryView(stats(), 'periodo');
    expect(view.pending).toEqual({ count: 8, share: 0.2 });
    expect(view.resolved).toEqual({ count: 10, share: 0.25 });
  });

  it('keeps zero counts and reports "no data" shares when the total is zero', () => {
    const view = toSummaryView(
      stats({
        totalComplaints: 0,
        supportsSum: 0,
        byStatus: [],
        byCategory: [{ category: category('agua', 'Agua'), count: 0 }],
        weekly: [{ weekStart: '2026-11-01', weekEnd: '2026-11-18', count: 0 }],
      }),
      'periodo',
    );
    expect(view.hasData).toBe(false);
    expect(view.pending).toEqual({ count: 0, share: null });
    expect(view.inManagement).toMatchObject({ count: 0, share: null });
    expect(view.resolved).toEqual({ count: 0, share: null });
    expect(view.categories.rows).toEqual([]);
    expect(view.maxWeekCount).toBe(0);
  });

  it('lists only categories with complaints, as a subset, and reports how many exist', () => {
    const view = toSummaryView(stats(), 'periodo');
    expect(view.categories.rows.map((row) => row.name)).toEqual(['Ascensores', 'Agua', 'Luz', 'Ruido']);
    expect(view.categories.withComplaints).toBe(5);
    expect(view.categories.rows[0]?.share).toBeCloseTo(0.35);
  });

  it('keeps the period-wide supports sum separate from the ranking', () => {
    expect(toSummaryView(stats(), 'periodo').supportsSumInPeriod).toBe(321);
  });

  it('labels weeks with real dates, partial weeks included', () => {
    const view = toSummaryView(stats(), 'periodo');
    expect(view.weeks.map((week) => week.label)).toEqual(['1 nov', '2–8 nov', '9–15 nov', '16–18 nov']);
    expect(view.weeks.map((week) => week.count).reduce((sum, count) => sum + count, 0)).toBe(40);
    expect(formatWeekLabel('2026-10-26', '2026-11-01')).toBe('26 oct–1 nov');
  });
});
