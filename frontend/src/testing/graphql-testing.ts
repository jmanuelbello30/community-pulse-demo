import { HttpTestingController, TestRequest } from '@angular/common/http/testing';
import { isObject } from '../app/core/graphql/decode';

// Test helpers: typed access to pending GraphQL requests and canned API answers.

export function operationNameOf(body: unknown): string {
  return isObject(body) && typeof body['operationName'] === 'string' ? body['operationName'] : '';
}

export function variablesOf(request: TestRequest): Record<string, unknown> {
  const body: unknown = request.request.body;
  return isObject(body) && isObject(body['variables']) ? body['variables'] : {};
}

export function pending(http: HttpTestingController, operation: string): TestRequest[] {
  return http.match((request) => request.url === '/graphql' && operationNameOf(request.body) === operation);
}

export function expectOperation(http: HttpTestingController, operation: string): TestRequest {
  const [first] = pending(http, operation);
  if (first === undefined) {
    throw new Error(`No pending ${operation} request`);
  }
  return first;
}

export function replyData(request: TestRequest, data: unknown): void {
  request.flush({ data });
}

export function replyError(request: TestRequest, code: string, status = 200): void {
  request.flush(
    { errors: [{ message: 'Error de prueba', extensions: { code } }], data: null },
    { status, statusText: status === 200 ? 'OK' : 'Error' },
  );
}

export function replyNetworkFailure(request: TestRequest): void {
  request.error(new ProgressEvent('error'), { status: 0, statusText: 'Unknown Error' });
}

export function userData(role: 'admin' | 'resident' = 'admin', name = 'Marcos Vidal'): Record<string, unknown> {
  return { id: '1', name, role, building: { name: 'Torres del Sol' }, activeSanction: null };
}

export function signInData(token: string, role: 'admin' | 'resident' = 'admin'): Record<string, unknown> {
  return {
    signIn: { token, expiresAt: '2026-12-01T12:00:00-03:00', user: userData(role) },
  };
}
