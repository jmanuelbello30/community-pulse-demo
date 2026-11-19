const PERCENT = new Intl.NumberFormat('es-CL', {
  style: 'percent',
  minimumFractionDigits: 1,
  maximumFractionDigits: 1,
});

const INTEGER = new Intl.NumberFormat('es-CL');

export const NO_DATA = 'Sin datos';

/** "20,0 %" for a share in [0, 1]; "Sin datos" when there is nothing to divide. */
export function formatShare(share: number | null): string {
  return share === null ? NO_DATA : PERCENT.format(share);
}

export function formatCount(value: number): string {
  return INTEGER.format(value);
}
