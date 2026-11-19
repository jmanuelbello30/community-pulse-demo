import { Routes } from '@angular/router';
import { adminGuard, authenticatedGuard, guestGuard, unavailableGuard } from './core/auth/guards';
import { ComplaintDetailPage } from './features/complaint-detail/complaint-detail-page';
import { LoginPage } from './features/login/login-page';
import { ConnectionPage, NotAvailablePage } from './features/session-screens/session-screens';
import { SummaryPage } from './features/summary/summary-page';
import { AdminShell } from './layout/admin-shell';

export const routes: Routes = [
  { path: 'ingresar', component: LoginPage, canActivate: [guestGuard], title: 'Ingresar · Community Pulse' },
  { path: 'sin-acceso', component: NotAvailablePage, canActivate: [authenticatedGuard], title: 'Sin acceso · Community Pulse' },
  { path: 'sin-conexion', component: ConnectionPage, canActivate: [unavailableGuard], title: 'Sin conexión · Community Pulse' },
  {
    path: '',
    component: AdminShell,
    canActivate: [adminGuard],
    children: [
      { path: '', pathMatch: 'full', redirectTo: 'resumen' },
      {
        path: 'resumen',
        component: SummaryPage,
        data: { crumbs: ['Resumen'] },
        title: 'Resumen · Community Pulse',
      },
      {
        path: 'resumen/reclamos/:id',
        component: ComplaintDetailPage,
        data: { crumbs: ['Resumen', 'Detalle del reclamo'] },
        title: 'Detalle del reclamo · Community Pulse',
      },
    ],
  },
  { path: '**', redirectTo: '' },
];
