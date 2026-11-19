import { ChangeDetectionStrategy, Component } from '@angular/core';

/** Community Pulse mark: a residential block with a pulse line (original project artwork). */
@Component({
  selector: 'cp-logo-mark',
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true" focusable="false">
      <path d="M3 21h18" />
      <path d="M5 21V7l8-4v18" />
      <path d="M19 21V11l-6-4" />
      <path d="M9 9v.01M9 13v.01M9 17v.01M16 14v.01M16 17v.01" />
    </svg>
  `,
  styles: `
    :host {
      display: inline-flex;
      width: 1.5rem;
      height: 1.5rem;
    }
    svg {
      width: 100%;
      height: 100%;
    }
  `,
})
export class LogoMarkComponent {}

/** Subtle illustration for the login brand panel: residential blocks joined by a pulse line. */
@Component({
  selector: 'cp-login-illustration',
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <svg viewBox="0 0 420 220" fill="none" aria-hidden="true" focusable="false" preserveAspectRatio="xMidYMax meet">
      <line x1="20" y1="190" x2="400" y2="190" stroke="#065f46" stroke-width="2" />
      <rect x="50" y="70" width="70" height="120" rx="3" fill="#043a2b" stroke="#047857" stroke-width="1.5" />
      <g fill="#10b981">
        <rect x="62" y="85" width="16" height="14" rx="1.5" fill-opacity="0.35" />
        <rect x="90" y="85" width="16" height="14" rx="1.5" fill-opacity="0.2" />
        <rect x="62" y="112" width="16" height="14" rx="1.5" fill-opacity="0.2" />
        <rect x="90" y="112" width="16" height="14" rx="1.5" fill="#34d399" fill-opacity="0.5" />
        <rect x="62" y="140" width="16" height="14" rx="1.5" fill-opacity="0.3" />
        <rect x="90" y="140" width="16" height="14" rx="1.5" fill-opacity="0.2" />
      </g>
      <rect x="76" y="172" width="18" height="18" fill="#022c22" />
      <rect x="135" y="35" width="95" height="155" rx="3" fill="#054534" stroke="#059669" stroke-width="1.7" />
      <g fill="#10b981">
        <rect x="150" y="52" width="18" height="14" rx="1.5" fill="#34d399" fill-opacity="0.65" />
        <rect x="180" y="52" width="18" height="14" rx="1.5" fill-opacity="0.25" />
        <rect x="204" y="52" width="12" height="14" rx="1.5" fill-opacity="0.25" />
        <rect x="150" y="78" width="18" height="14" rx="1.5" fill-opacity="0.25" />
        <rect x="180" y="78" width="18" height="14" rx="1.5" fill="#34d399" fill-opacity="0.7" />
        <rect x="204" y="78" width="12" height="14" rx="1.5" fill-opacity="0.25" />
        <rect x="150" y="104" width="18" height="14" rx="1.5" fill-opacity="0.3" />
        <rect x="180" y="104" width="18" height="14" rx="1.5" fill-opacity="0.2" />
        <rect x="204" y="104" width="12" height="14" rx="1.5" fill="#34d399" fill-opacity="0.4" />
        <rect x="150" y="130" width="18" height="14" rx="1.5" fill="#34d399" fill-opacity="0.5" />
        <rect x="180" y="130" width="18" height="14" rx="1.5" fill-opacity="0.25" />
        <rect x="204" y="130" width="12" height="14" rx="1.5" fill-opacity="0.25" />
      </g>
      <line x1="182" y1="35" x2="182" y2="22" stroke="#10b981" stroke-width="2" />
      <circle cx="182" cy="20" r="3.5" fill="#34d399" />
      <circle cx="182" cy="20" r="7" stroke="#34d399" stroke-width="1" opacity="0.6" />
      <rect x="245" y="85" width="80" height="105" rx="3" fill="#043a2b" stroke="#047857" stroke-width="1.5" />
      <g fill="#10b981">
        <rect x="260" y="100" width="20" height="14" rx="1.5" fill-opacity="0.2" />
        <rect x="290" y="100" width="20" height="14" rx="1.5" fill="#34d399" fill-opacity="0.45" />
        <rect x="260" y="125" width="20" height="14" rx="1.5" fill-opacity="0.3" />
        <rect x="290" y="125" width="20" height="14" rx="1.5" fill-opacity="0.2" />
      </g>
      <path d="M 30 150 Q 80 140 100 130 T 170 120 T 235 90 T 310 110 T 385 130" stroke="#6ee7b7" stroke-width="2" stroke-linecap="round" stroke-dasharray="4 4" opacity="0.85" />
      <g stroke-width="1.5">
        <circle cx="95" cy="125" r="14" fill="#065f46" stroke="#34d399" />
        <circle cx="195" cy="85" r="16" fill="#059669" stroke="#a7f3d0" stroke-width="1.8" />
        <circle cx="305" cy="105" r="14" fill="#065f46" stroke="#34d399" />
      </g>
      <g stroke="#d1fae5" stroke-width="1.3" stroke-linecap="round">
        <circle cx="95" cy="121" r="2.4" />
        <path d="M90.5 130c.6-3 8.4-3 9 0" />
        <circle cx="195" cy="81" r="2.6" stroke="#fff" />
        <path d="M190 91c.7-3.6 9.3-3.6 10 0" stroke="#fff" />
        <circle cx="305" cy="101" r="2.4" />
        <path d="M300.500 110c.6-3 8.400-3 9 0" />
      </g>
    </svg>
  `,
  styles: `
    :host {
      display: block;
    }
    svg {
      display: block;
      width: 100%;
      height: 100%;
    }
  `,
})
export class LoginIllustrationComponent {}
