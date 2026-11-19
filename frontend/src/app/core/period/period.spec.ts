import {
  daysInMonth,
  inclusiveDays,
  parseIsoDate,
  shiftMonth,
  todayInReportZone,
  toEpochDay,
} from './calendar-date';
import { buildMonthOptions, parsePeriodParams, rangeToQueryParams } from './period';

describe('calendar dates', () => {
  it('rejects days that do not exist', () => {
    expect(parseIsoDate('2026-02-29')).toBeNull();
    expect(parseIsoDate('2026-13-01')).toBeNull();
    expect(parseIsoDate('2026-1-01')).toBeNull();
    expect(parseIsoDate('hola')).toBeNull();
    expect(parseIsoDate('2028-02-29')).toEqual({ year: 2028, month: 2, day: 29 });
  });

  it('counts inclusive days across leap years and month ends', () => {
    expect(inclusiveDays({ year: 2026, month: 11, day: 1 }, { year: 2026, month: 11, day: 30 })).toBe(30);
    expect(inclusiveDays({ year: 2027, month: 1, day: 1 }, { year: 2027, month: 12, day: 31 })).toBe(365);
    expect(inclusiveDays({ year: 2028, month: 1, day: 1 }, { year: 2028, month: 12, day: 31 })).toBe(366);
    expect(toEpochDay({ year: 1970, month: 1, day: 1 })).toBe(0);
    expect(daysInMonth(2026, 2)).toBe(28);
  });

  it('shifts months across year boundaries', () => {
    expect(shiftMonth(2026, 1, -1)).toEqual({ year: 2025, month: 12 });
    expect(shiftMonth(2026, 11, -11)).toEqual({ year: 2025, month: 12 });
  });

  it('reads today in the Santiago calendar, not in UTC', () => {
    // 23:30 on 15 June in Santiago (UTC-4 in winter) is already 16 June in UTC.
    expect(todayInReportZone(new Date('2026-06-16T03:30:00Z'))).toEqual({ year: 2026, month: 6, day: 15 });
    // 00:30 on 1 January in Santiago (UTC-3 in summer) is 03:30Z on the same day.
    expect(todayInReportZone(new Date('2027-01-01T03:30:00Z'))).toEqual({ year: 2027, month: 1, day: 1 });
  });
});

describe('month options', () => {
  const today = { year: 2026, month: 11, day: 18 };

  it('lists the last 12 months, the current one ending today', () => {
    const options = buildMonthOptions(today);
    expect(options).toHaveLength(12);
    expect(options[0]?.label).toBe('Noviembre 2026');
    expect(rangeToQueryParams(options[0]?.range ?? { from: today, to: today })).toEqual({
      from: '2026-11-01',
      to: '2026-11-18',
    });
    expect(options[1]?.label).toBe('Octubre 2026');
    expect(options[1] && rangeToQueryParams(options[1].range)).toEqual({ from: '2026-10-01', to: '2026-10-31' });
    expect(options[11]?.label).toBe('Diciembre 2025');
  });
});

describe('period URL parameters', () => {
  it('uses the default when nothing is given', () => {
    expect(parsePeriodParams(null, null)).toEqual({ kind: 'default' });
  });

  it('accepts a valid range', () => {
    expect(parsePeriodParams('2026-11-05', '2026-11-12').kind).toBe('valid');
  });

  it.each([
    ['only from', '2026-11-05', null],
    ['only to', null, '2026-11-05'],
    ['malformed date', '2026-11-5', '2026-11-12'],
    ['impossible date', '2026-02-30', '2026-03-12'],
    ['inverted range', '2026-11-12', '2026-11-05'],
    ['longer than 366 days', '2025-01-01', '2026-11-12'],
  ])('flags %s as invalid', (_label, from, to) => {
    expect(parsePeriodParams(from, to)).toEqual({ kind: 'invalid' });
  });

  it('allows exactly 366 days', () => {
    expect(parsePeriodParams('2028-01-01', '2028-12-31').kind).toBe('valid');
  });
});
