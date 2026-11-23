import { Component } from '@angular/core';
import { TestBed } from '@angular/core/testing';
import { Router, provideRouter } from '@angular/router';
import { RouterTestingHarness } from '@angular/router/testing';
import { formatIsoDate } from './calendar-date';
import { PeriodController } from './period-controller';

@Component({ template: '' })
class BlankPage {}

describe('PeriodController', () => {
  let harness: RouterTestingHarness;

  beforeEach(async () => {
    // 18 Nov 2026, 15:00 in Santiago: still the 18th there.
    vi.useFakeTimers({ toFake: ['Date'] });
    vi.setSystemTime(new Date('2026-11-18T18:00:00Z'));
    TestBed.configureTestingModule({
      providers: [provideRouter([{ path: 'page', component: BlankPage }])],
    });
    harness = await RouterTestingHarness.create();
  });

  afterEach(() => vi.useRealTimers());

  /** Creates the controller as a page does, after navigating to the URL. */
  async function controllerFor(url: string): Promise<PeriodController> {
    await harness.navigateByUrl(url);
    return TestBed.runInInjectionContext(() => new PeriodController());
  }

  it('lists the last 12 months and ends the current one today', async () => {
    const controller = await controllerFor('/page');
    expect(controller.monthOptions).toHaveLength(12);
    const [current] = controller.monthOptions;
    expect(current?.key).toBe('2026-11');
    expect(current && formatIsoDate(current.range.from)).toBe('2026-11-01');
    expect(current && formatIsoDate(current.range.to)).toBe('2026-11-18');
  });

  it('shows the current month when the URL has no period', async () => {
    const controller = await controllerFor('/page');
    expect(controller.selectedKey()).toBe('2026-11');
    expect(controller.invalidUrlPeriod()).toBe(false);
    expect(controller.customLabel()).toBeNull();
  });

  it('reads a valid month from the URL', async () => {
    const controller = await controllerFor('/page?from=2026-10-01&to=2026-10-31');
    expect(controller.selectedKey()).toBe('2026-10');
    expect(controller.customLabel()).toBeNull();
  });

  it('labels a valid range that is not a month as a custom period', async () => {
    const controller = await controllerFor('/page?from=2026-09-01&to=2026-11-18');
    expect(controller.selectedKey()).toBe(controller.customKey);
    expect(controller.customLabel()).toBe('Período personalizado: 1 sep 2026 – 18 nov 2026');
    expect(formatIsoDate(controller.range().from)).toBe('2026-09-01');
  });

  it.each([
    ['inverted', '/page?from=2026-11-10&to=2026-11-01'],
    ['not a calendar day', '/page?from=2026-02-30&to=2026-03-10'],
    ['half specified', '/page?from=2026-11-01'],
    ['malformed', '/page?from=hoy&to=ayer'],
    ['longer than 366 days', '/page?from=2025-01-01&to=2026-11-18'],
  ])('reports a %s period and falls back to the current month', async (_name, url) => {
    const controller = await controllerFor(url);
    expect(controller.invalidUrlPeriod()).toBe(true);
    expect(controller.selectedKey()).toBe('2026-11');
  });

  it('writes the chosen month to the URL and ignores the custom entry', async () => {
    const controller = await controllerFor('/page');
    const router = TestBed.inject(Router);
    controller.selectKey('2026-09');
    await vi.waitFor(() => expect(router.url).toBe('/page?from=2026-09-01&to=2026-09-30'));
    controller.selectKey(controller.customKey);
    expect(router.url).toBe('/page?from=2026-09-01&to=2026-09-30');
  });
});
