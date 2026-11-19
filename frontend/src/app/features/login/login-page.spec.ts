import { provideHttpClient, withInterceptors } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { ComponentFixture, TestBed } from '@angular/core/testing';
import { Router, provideRouter } from '@angular/router';
import { SessionService } from '../../core/auth/session.service';
import { authInterceptor } from '../../core/graphql/auth.interceptor';
import {
  expectOperation,
  pending,
  replyData,
  replyError,
  replyNetworkFailure,
  signInData,
  variablesOf,
} from '../../../testing/graphql-testing';
import { LoginPage } from './login-page';

describe('LoginPage', () => {
  let fixture: ComponentFixture<LoginPage>;
  let http: HttpTestingController;
  let root: HTMLElement;
  let navigate: ReturnType<typeof vi.spyOn>;

  beforeEach(async () => {
    sessionStorage.clear();
    TestBed.configureTestingModule({
      providers: [
        provideRouter([]),
        provideHttpClient(withInterceptors([authInterceptor])),
        provideHttpClientTesting(),
      ],
    });
    http = TestBed.inject(HttpTestingController);
    navigate = vi.spyOn(TestBed.inject(Router), 'navigateByUrl').mockResolvedValue(true);
    await TestBed.inject(SessionService).ensureRestored();
    fixture = TestBed.createComponent(LoginPage);
    root = fixture.nativeElement;
    await fixture.whenStable();
  });

  afterEach(() => http.verify());

  function field(id: string): HTMLInputElement {
    const element = root.querySelector<HTMLInputElement>(`#${id}`);
    if (element === null) {
      throw new Error(`Missing #${id}`);
    }
    return element;
  }

  function type(id: string, value: string): void {
    const input = field(id);
    input.value = value;
    input.dispatchEvent(new Event('input'));
  }

  async function submit(): Promise<void> {
    root.querySelector('form')?.dispatchEvent(new Event('submit'));
    await fixture.whenStable();
  }

  /** Lets pending promises finish and renders the result. */
  async function settle(): Promise<void> {
    await new Promise<void>((resolve) => setTimeout(resolve));
    fixture.detectChanges();
    await fixture.whenStable();
  }

  function text(): string {
    return root.textContent ?? '';
  }

  it('shows the required messages and sends nothing when the fields are empty', async () => {
    await submit();
    expect(text()).toContain('El correo electrónico es obligatorio para ingresar.');
    expect(text()).toContain('Ingresa tu contraseña para continuar.');
    expect(field('email').getAttribute('aria-invalid')).toBe('true');
    expect(pending(http, 'SignIn')).toHaveLength(0);
  });

  it('signs in, sends the trimmed email and goes to the panel', async () => {
    type('email', '  marcos.vidal@demo.example ');
    type('password', 'secret');
    await submit();
    const request = expectOperation(http, 'SignIn');
    expect(variablesOf(request)).toEqual({ email: 'marcos.vidal@demo.example', password: 'secret' });
    replyData(request, signInData('token-a'));
    await fixture.whenStable();
    expect(navigate).toHaveBeenCalledWith('/');
  });

  it('shows a generic message for wrong credentials, keeps the email and clears the password', async () => {
    type('email', 'marcos.vidal@demo.example');
    type('password', 'wrong');
    await submit();
    replyError(expectOperation(http, 'SignIn'), 'INVALID_CREDENTIALS');
    await settle();
    expect(text()).toContain('El correo electrónico o la contraseña no son correctos');
    expect(field('email').value).toBe('marcos.vidal@demo.example');
    expect(field('password').value).toBe('');
    expect(navigate).not.toHaveBeenCalled();
  });

  it('shows a connection problem apart from wrong credentials and allows retrying', async () => {
    type('email', 'marcos.vidal@demo.example');
    type('password', 'secret');
    await submit();
    replyNetworkFailure(expectOperation(http, 'SignIn'));
    await settle();
    expect(text()).toContain('Problema de conexión');
    expect(text()).not.toContain('no son correctos');
    expect(field('email').value).toBe('marcos.vidal@demo.example');

    root.querySelector<HTMLButtonElement>('.retry')?.click();
    await settle();
    replyData(expectOperation(http, 'SignIn'), signInData('token-a'));
    await settle();
    expect(navigate).toHaveBeenCalledWith('/');
  });

  it('prevents a double submit while the request is pending', async () => {
    type('email', 'marcos.vidal@demo.example');
    type('password', 'secret');
    await submit();
    await submit();
    expect(pending(http, 'SignIn')).toHaveLength(1);
    expect(root.querySelector<HTMLButtonElement>('.submit')?.disabled).toBe(true);
    expect(text()).toContain('Ingresando…');
  });

  it('shows and hides the password without submitting the form', async () => {
    type('password', 'secret');
    const toggle = root.querySelector<HTMLButtonElement>('.toggle');
    expect(field('password').type).toBe('password');
    toggle?.click();
    await fixture.whenStable();
    expect(field('password').type).toBe('text');
    expect(toggle?.getAttribute('aria-label')).toBe('Ocultar contraseña');
    toggle?.click();
    await fixture.whenStable();
    expect(field('password').type).toBe('password');
    expect(pending(http, 'SignIn')).toHaveLength(0);
  });

  it('does not store the password anywhere', async () => {
    type('email', 'marcos.vidal@demo.example');
    type('password', 'very-secret-value');
    await submit();
    replyData(expectOperation(http, 'SignIn'), signInData('token-a'));
    await fixture.whenStable();
    expect(JSON.stringify(sessionStorage)).not.toContain('very-secret-value');
    expect(JSON.stringify(localStorage)).not.toContain('very-secret-value');
  });
});
