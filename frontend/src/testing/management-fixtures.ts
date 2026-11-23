// Canned API answers of the complaint management operations (shape of the real GraphQL contract).

export function category(id = '1', name = 'Agua', slug = 'agua'): Record<string, unknown> {
  return { id, name, slug };
}

export function listNode(id: string, overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    id,
    title: `Reclamo ${id}`,
    status: 'NEW',
    anonymous: false,
    supportsCount: 3,
    createdAt: '2026-11-12T15:00:00-03:00',
    hidden: false,
    category: category(),
    ...overrides,
  };
}

export function listData(
  nodes: readonly Record<string, unknown>[],
  info: Record<string, unknown> = {},
): Record<string, unknown> {
  return {
    adminComplaints: {
      nodes,
      pageInfo: {
        hasNextPage: false,
        hasPreviousPage: false,
        startCursor: nodes.length > 0 ? 'c1' : null,
        endCursor: nodes.length > 0 ? 'c20' : null,
        ...info,
      },
    },
  };
}

export function changeNode(id: string, overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    id,
    fromStatus: 'NEW',
    toStatus: 'IN_REVIEW',
    note: null,
    createdAt: '2026-11-15T09:30:00-03:00',
    changedBy: { name: 'Marcos Vidal' },
    ...overrides,
  };
}

export function complaintFields(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    id: '12',
    title: 'Filtración en el estacionamiento',
    description: 'Cae agua sobre los puestos 14 y 15.',
    status: 'NEW',
    anonymous: false,
    supportsCount: 28,
    createdAt: '2026-11-12T15:00:00-03:00',
    category: category(),
    author: { name: 'Ana Morales', unit: 'A-101' },
    hidden: false,
    hiddenAt: null,
    hiddenReason: null,
    hiddenBy: null,
    ...overrides,
  };
}

export function hiddenFields(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    hidden: true,
    hiddenAt: '2026-11-16T10:00:00-03:00',
    hiddenReason: 'Contenido repetido',
    hiddenBy: { name: 'Marcos Vidal' },
    ...overrides,
  };
}

export function detailData(
  complaint: Record<string, unknown> = {},
  changes: readonly Record<string, unknown>[] = [],
  info: Record<string, unknown> = {},
): Record<string, unknown> {
  return {
    adminComplaint: {
      ...complaintFields(complaint),
      statusHistory: {
        nodes: changes,
        pageInfo: { hasNextPage: false, endCursor: changes.length > 0 ? 'h-end' : null, ...info },
      },
    },
  };
}

export function historyData(
  changes: readonly Record<string, unknown>[],
  info: Record<string, unknown> = {},
  anonymous = false,
): Record<string, unknown> {
  return {
    adminComplaint: {
      anonymous,
      statusHistory: { nodes: changes, pageInfo: { hasNextPage: false, endCursor: 'h-end', ...info } },
    },
  };
}

export function statusPayload(
  complaint: Record<string, unknown>,
  statusChange: Record<string, unknown> | null,
): Record<string, unknown> {
  return { updateComplaintStatus: { complaint: complaintFields(complaint), statusChange } };
}

export function hidePayload(complaint: Record<string, unknown>): Record<string, unknown> {
  return { hideComplaint: { complaint: complaintFields(complaint) } };
}

export function restorePayload(complaint: Record<string, unknown>): Record<string, unknown> {
  return { restoreComplaint: { complaint: complaintFields(complaint) } };
}
