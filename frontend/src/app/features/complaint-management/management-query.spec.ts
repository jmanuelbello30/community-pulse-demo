import { convertToParamMap } from '@angular/router';
import {
  DEFAULT_FILTERS,
  FIRST_PAGE,
  ListQuery,
  hasActiveFilters,
  matchesFilters,
  parseListQuery,
  toQueryParams,
} from './management-query';
import { countChars, noteProblem, reasonProblem } from './management-validation';

function parse(params: Record<string, string | string[]>): ReturnType<typeof parseListQuery> {
  return parseListQuery(convertToParamMap(params));
}

describe('management URL query', () => {
  it('uses the defaults for an empty URL (visibility: all)', () => {
    expect(parse({})).toEqual({ query: { ...DEFAULT_FILTERS, page: FIRST_PAGE }, ignored: false });
  });

  it('reads filters and a forward cursor', () => {
    const { query, ignored } = parse({ category: '3', status: 'in_review', visibility: 'hidden', reports: 'pending', after: 'abc_-1' });
    expect(ignored).toBe(false);
    expect(query).toEqual({
      category: '3',
      status: 'IN_REVIEW',
      visibility: 'hidden',
      pendingReports: true,
      page: { kind: 'after', cursor: 'abc_-1' },
    });
  });

  it('reads a backward cursor', () => {
    expect(parse({ before: 'xyz' }).query.page).toEqual({ kind: 'before', cursor: 'xyz' });
  });

  it.each([
    [{ status: 'archived' }],
    [{ visibility: 'secret' }],
    [{ reports: 'all' }],
    [{ reports: ['pending', 'pending'] }],
    [{ category: 'abc' }],
    [{ category: '0' }],
    [{ category: '12abc' }],
    [{ after: 'not a cursor!' }],
    [{ after: 'a', before: 'b' }],
    [{ status: ['new', 'resolved'] }],
  ])('ignores and reports invalid parameters %j', (params) => {
    const { query, ignored } = parse(params);
    expect(ignored).toBe(true);
    expect(query).toEqual({ ...DEFAULT_FILTERS, page: FIRST_PAGE });
  });

  it('writes only what differs from the defaults', () => {
    const query: ListQuery = { ...DEFAULT_FILTERS, page: FIRST_PAGE };
    expect(toQueryParams(query)).toEqual({});
    expect(toQueryParams({ ...query, status: 'RESOLVED', visibility: 'visible', pendingReports: true, page: { kind: 'after', cursor: 'c' } })).toEqual({
      status: 'resolved',
      visibility: 'visible',
      reports: 'pending',
      after: 'c',
    });
  });

  it('does not carry the summary period', () => {
    expect(toQueryParams(parse({ from: '2026-11-01', to: '2026-11-30' }).query)).toEqual({});
  });

  it('knows when filters are active', () => {
    expect(hasActiveFilters(DEFAULT_FILTERS)).toBe(false);
    expect(hasActiveFilters({ ...DEFAULT_FILTERS, visibility: 'visible' })).toBe(true);
  });

  it('decides whether a complaint still belongs in a list', () => {
    const complaint = { category: { id: '1' }, status: 'NEW' as const, hidden: false, hasPendingReports: false };
    expect(matchesFilters(complaint, DEFAULT_FILTERS)).toBe(true);
    expect(matchesFilters(complaint, { ...DEFAULT_FILTERS, status: 'RESOLVED' })).toBe(false);
    expect(matchesFilters(complaint, { ...DEFAULT_FILTERS, visibility: 'hidden' })).toBe(false);
    expect(matchesFilters({ ...complaint, hidden: true }, { ...DEFAULT_FILTERS, visibility: 'visible' })).toBe(false);
    expect(matchesFilters(complaint, { ...DEFAULT_FILTERS, category: '2' })).toBe(false);
    const pending = { ...DEFAULT_FILTERS, pendingReports: true };
    expect(matchesFilters(complaint, pending)).toBe(false);
    expect(matchesFilters({ ...complaint, hasPendingReports: true }, pending)).toBe(true);
  });
});

describe('management validation', () => {
  it('counts Unicode characters after trimming, like the backend', () => {
    expect(countChars('  hola  ')).toBe(4);
    expect(countChars('😀'.repeat(500))).toBe(500);
  });

  it('accepts exactly 500 characters and rejects 501 for the note', () => {
    expect(noteProblem('a'.repeat(500))).toBeNull();
    expect(noteProblem('a'.repeat(501))).toBe('too_long');
    expect(noteProblem('😀'.repeat(500))).toBeNull();
    expect(noteProblem('')).toBeNull();
  });

  it('requires a reason that is not blank and at most 500 characters', () => {
    expect(reasonProblem('   ')).toBe('blank');
    expect(reasonProblem('motivo')).toBeNull();
    expect(reasonProblem('a'.repeat(501))).toBe('too_long');
  });
});
