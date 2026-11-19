import { ChangeDetectionStrategy, Component, ElementRef, computed, inject, signal, viewChild } from '@angular/core';
import { FormControl, FormGroup, ReactiveFormsModule, Validators } from '@angular/forms';
import { Router } from '@angular/router';
import { SessionService } from '../../core/auth/session.service';
import { LoginIllustrationComponent, LogoMarkComponent } from '../../shared/ui/brand';
import { IconComponent } from '../../shared/ui/icon';

type LoginProblem = 'invalid-credentials' | 'connection' | null;

@Component({
  selector: 'cp-login-page',
  imports: [ReactiveFormsModule, IconComponent, LogoMarkComponent, LoginIllustrationComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  templateUrl: './login-page.html',
  styleUrl: './login-page.scss',
})
export class LoginPage {
  private readonly session = inject(SessionService);
  private readonly router = inject(Router);

  private readonly emailField = viewChild<ElementRef<HTMLInputElement>>('emailField');
  private readonly passwordField = viewChild<ElementRef<HTMLInputElement>>('passwordField');

  protected readonly form = new FormGroup({
    email: new FormControl('', { nonNullable: true, validators: [Validators.required] }),
    password: new FormControl('', { nonNullable: true, validators: [Validators.required] }),
  });

  protected readonly submitting = signal(false);
  protected readonly showPassword = signal(false);
  protected readonly submitted = signal(false);
  protected readonly problem = signal<LoginProblem>(null);

  protected readonly notice = computed(() => {
    const state = this.session.state();
    if (state.status !== 'anonymous') {
      return null;
    }
    switch (state.notice) {
      case 'expired':
        return 'Tu sesión expiró. Ingresa nuevamente para continuar.';
      case 'sign-out-unconfirmed':
        return 'Cerraste sesión en este dispositivo. No pudimos confirmar el cierre en el servidor; la sesión podría seguir vigente hasta que venza.';
      default:
        return null;
    }
  });

  protected get emailMissing(): boolean {
    return this.submitted() && this.form.controls.email.invalid;
  }

  protected get passwordMissing(): boolean {
    return this.submitted() && this.form.controls.password.invalid;
  }

  protected togglePassword(): void {
    this.showPassword.update((visible) => !visible);
  }

  protected async submit(): Promise<void> {
    if (this.submitting()) {
      return;
    }
    this.submitted.set(true);
    this.problem.set(null);
    if (this.form.invalid) {
      const target = this.form.controls.email.invalid ? this.emailField() : this.passwordField();
      target?.nativeElement.focus();
      return;
    }

    this.session.clearNotice();
    this.submitting.set(true);
    const { email, password } = this.form.getRawValue();
    const outcome = await this.session.signIn(email.trim(), password);
    this.submitting.set(false);

    switch (outcome) {
      case 'ok':
        // The password is never kept: the form dies with this page.
        this.form.controls.password.reset('');
        await this.router.navigateByUrl('/');
        break;
      case 'invalid-credentials':
        this.problem.set('invalid-credentials');
        this.submitted.set(false);
        this.form.controls.password.reset('');
        this.passwordField()?.nativeElement.focus();
        break;
      case 'connection':
        // The password stays in memory only so "Volver a intentar" works; it is never stored.
        this.problem.set('connection');
        break;
      case 'stale':
        break;
    }
  }
}
