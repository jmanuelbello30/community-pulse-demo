import { Routes } from '@angular/router';
import { adminGuard, authenticatedGuard, guestGuard, homeRedirect, residentGuard, unavailableGuard } from './core/auth/guards';
import { ComplaintDetailPage } from './features/complaint-detail/complaint-detail-page';
import { ManagementDetail } from './features/complaint-management/management-detail';
import { ManagementPage } from './features/complaint-management/management-page';
import { unsavedWorkGuard } from './features/complaint-management/unsaved-work';
import { LoginPage } from './features/login/login-page';
import { ConnectionPage, NotAvailablePage } from './features/session-screens/session-screens';
import { SummaryPage } from './features/summary/summary-page';
import { AdminShell } from './layout/admin-shell';

export const routes: Routes = [
  { path: '', pathMatch: 'full', redirectTo: homeRedirect },
  { path: 'ingresar', component: LoginPage, canActivate: [guestGuard], title: 'Ingresar · Community Pulse' },
  { path: 'sin-acceso', component: NotAvailablePage, canActivate: [authenticatedGuard], title: 'Sin acceso · Community Pulse' },
  { path: 'sin-conexion', component: ConnectionPage, canActivate: [unavailableGuard], title: 'Sin conexión · Community Pulse' },
  {
    path: 'residente',
    canActivate: [residentGuard],
    loadComponent: () => import('./layout/resident-shell').then((module) => module.ResidentShell),
    children: [
      { path: '', pathMatch: 'full', redirectTo: 'reclamos' },
      { path: 'reclamos', loadComponent: () => import('./features/resident-complaints/resident-list').then((module) => module.ResidentListPage), title: 'Mi comunidad · Community Pulse' },
      { path: 'reclamos/nuevo', loadComponent: () => import('./features/resident-complaints/resident-publish').then((module) => module.ResidentPublishPage), title: 'Publicar un reclamo · Community Pulse' },
      { path: 'reclamos/:id', loadComponent: () => import('./features/resident-complaints/resident-detail').then((module) => module.ResidentDetailPage), title: 'Detalle del reclamo · Community Pulse' },
    ],
  },
  {
    path: '',
    component: AdminShell,
    canActivate: [adminGuard],
    children: [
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
      {
        path: 'asamblea',
        // Lazy: the report and its print styles are not needed to open the other screens.
        loadComponent: () => import('./features/assembly/assembly-page').then((module) => module.AssemblyPage),
        data: { crumbs: ['Asamblea'] },
        title: 'Asamblea · Community Pulse',
      },
      {
        path: 'reclamos',
        component: ManagementPage,
        data: { crumbs: ['Reclamos'] },
        title: 'Reclamos · Community Pulse',
        children: [
          {
            path: ':id',
            component: ManagementDetail,
            data: { crumbs: ['Reclamos', 'Detalle del reclamo'] },
            // 'always' also runs the guard when only the id, filters or page change.
            runGuardsAndResolvers: 'always',
            canDeactivate: [unsavedWorkGuard],
          },
        ],
      },
    ],
  },
  { path: '**', redirectTo: '' },
];
