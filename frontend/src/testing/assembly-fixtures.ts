// Canned `assemblyReport` answers (shape of the real GraphQL contract).

export const NO_COUNTS = [
  { status: 'NEW', count: 0 },
  { status: 'IN_REVIEW', count: 0 },
  { status: 'IN_PROGRESS', count: 0 },
  { status: 'RESOLVED', count: 0 },
];

export function rankedNode(id: string, overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    id,
    title: `Reclamo ${id}`,
    status: 'NEW',
    anonymous: false,
    createdAt: '2026-11-12T15:00:00-03:00',
    affectedCount: 5,
    hasPendingReports: false,
    category: { id: '1', name: 'Agua', slug: 'agua' },
    ...overrides,
  };
}

export function assemblyData(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    assemblyReport: {
      community: { id: '1', name: 'Torres del Sol' },
      period: { from: '2026-11-01', to: '2026-11-18', timeZone: 'America/Santiago', days: 18 },
      generatedAt: '2026-11-18T18:45:00-03:00',
      totalComplaints: 40,
      statusTotals: [
        { status: 'NEW', count: 8 },
        { status: 'IN_REVIEW', count: 10 },
        { status: 'IN_PROGRESS', count: 12 },
        { status: 'RESOLVED', count: 10 },
      ],
      categories: [
        { category: { id: '3', name: 'Ascensores', slug: 'ascensores' }, count: 14 },
        { category: { id: '1', name: 'Agua', slug: 'agua' }, count: 11 },
        { category: { id: '2', name: 'Luz', slug: 'luz' }, count: 9 },
        { category: { id: '4', name: 'Ruido', slug: 'ruido' }, count: 6 },
        { category: { id: '5', name: 'Limpieza', slug: 'limpieza' }, count: 0 },
      ],
      prioritizedComplaints: [rankedNode('1', { affectedCount: 34 }), rankedNode('2', { affectedCount: 28 })],
      ...overrides,
    },
  };
}

export function emptyAssemblyData(): Record<string, unknown> {
  return assemblyData({
    totalComplaints: 0,
    statusTotals: NO_COUNTS,
    categories: [{ category: { id: '1', name: 'Agua', slug: 'agua' }, count: 0 }],
    prioritizedComplaints: [],
  });
}
