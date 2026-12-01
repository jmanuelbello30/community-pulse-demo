import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { signal } from '@angular/core';
import { TestBed } from '@angular/core/testing';
import { Router, provideRouter } from '@angular/router';
import { RouterTestingHarness } from '@angular/router/testing';
import { expectOperation, replyData } from '../../testing/graphql-testing';
import { SessionIdentity } from '../core/auth/session-identity';
import { SessionService } from '../core/auth/session.service';
import { ResidentDetailPage } from '../features/resident-complaints/resident-detail';
import { ResidentPublishPage } from '../features/resident-complaints/resident-publish';
import { ResidentShell } from './resident-shell';

const category = { id: '2', name: 'Agua', slug: 'agua' };
const complaint = {
  id: '35', title: 'Filtración', description: 'Cae agua.', status: 'NEW', category,
  anonymous: true, author: null, viewerIsAuthor: true, viewerHasSupported: false,
  hasPendingReports: false, viewerHasReported: false, viewerHasPendingReport: false,
  supportsCount: 0, createdAt: '2026-11-10T12:00:00-03:00', resolution: null,
};
const base = '/residente/reclamos';

describe('resident shell publication notification', () => {
  beforeEach(() => {
    TestBed.configureTestingModule({
      providers: [
        provideRouter([{
          path: 'residente', component: ResidentShell, children: [
            { path: 'reclamos/nuevo', component: ResidentPublishPage },
            { path: 'reclamos/:id', component: ResidentDetailPage },
          ],
        }]),
        provideHttpClient(),
        provideHttpClientTesting(),
        { provide: SessionService, useValue: {
          user: signal({ role: 'resident', communityName: 'Los Alerces', name: 'Test', activeSanction: null }),
        } },
      ],
    });
  });

  afterEach(() => {
    TestBed.inject(HttpTestingController).verify();
    TestBed.inject(SessionIdentity).clear();
    vi.useRealTimers();
  });

  async function publish() {
    const http = TestBed.inject(HttpTestingController);
    const harness = await RouterTestingHarness.create(`${base}/nuevo`);
    replyData(expectOperation(http, 'ResidentCategories'), { categories: [category] });
    harness.detectChanges();
    const root: HTMLElement = harness.fixture.nativeElement;
    const region = root.querySelector('.publication-toast[role="status"][aria-live="polite"][aria-atomic="true"]');
    if (!region) throw new Error('Missing live region');
    expect(region.textContent?.trim()).toBe('');
    const title = root.querySelector<HTMLInputElement>('#publish-title');
    const description = root.querySelector<HTMLTextAreaElement>('#publish-description');
    const select = root.querySelector<HTMLSelectElement>('#publish-category');
    if (!title || !description || !select || !title.form) throw new Error('Missing draft form');
    title.value = complaint.title;
    description.value = complaint.description;
    select.value = category.id;
    title.dispatchEvent(new Event('input'));
    description.dispatchEvent(new Event('input'));
    select.dispatchEvent(new Event('change'));
    title.form.dispatchEvent(new Event('submit', { cancelable: true }));
    expect(region.textContent?.trim()).toBe('');
    replyData(expectOperation(http, 'CreateComplaint'), { createComplaint: { complaint: { id: '35' } } });
    harness.detectChanges();
    expect(region.textContent?.trim()).toBe('');
    await harness.fixture.whenStable();
    harness.detectChanges();
    expect(TestBed.inject(Router).url).toBe(`${base}/35`);
    replyData(expectOperation(http, 'ResidentComplaintDetail'), { complaint });
    harness.detectChanges();
    expect(root.querySelector('.publication-toast')).toBe(region);
    expect(region.textContent?.trim()).toBe('Reclamo publicado');
    expect(root.textContent?.match(/Reclamo publicado/g)).toHaveLength(1);
    return { harness, region };
  }

  it('clears the notification on leaving the published detail and does not replay on return', async () => {
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] });
    const { harness, region } = await publish();
    const http = TestBed.inject(HttpTestingController);
    await harness.navigateByUrl(`${base}/36`);
    replyData(expectOperation(http, 'ResidentComplaintDetail'), { complaint: { ...complaint, id: '36' } });
    harness.detectChanges();
    expect(region.textContent?.trim()).toBe('');
    await harness.navigateByUrl(`${base}/35`);
    replyData(expectOperation(http, 'ResidentComplaintDetail'), { complaint });
    harness.detectChanges();
    expect(region.textContent?.trim()).toBe('');
  });

  it('expires the notification even without another navigation', async () => {
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] });
    const { harness, region } = await publish();
    vi.advanceTimersByTime(6000);
    harness.detectChanges();
    expect(region.textContent?.trim()).toBe('');
  });

  it('hides a visible notification when the session epoch changes', async () => {
    const { harness, region } = await publish();
    TestBed.inject(SessionIdentity).establish('new-session-test');
    harness.detectChanges();
    expect(region.textContent?.trim()).toBe('');
    replyData(expectOperation(TestBed.inject(HttpTestingController), 'ResidentComplaintDetail'), { complaint });
  });
});
