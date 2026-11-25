import { HttpClient, HttpContext, HttpContextToken, HttpErrorResponse } from '@angular/common/http';
import { Injectable, inject } from '@angular/core';
import { Observable } from 'rxjs';
import { SessionIdentity } from '../auth/session-identity';
import { Decoder, ResponseShapeError, isObject, readArray, readObject } from './decode';
import {
  ErrorDetails,
  GraphqlErrorCode,
  GraphqlErrorMetadata,
  GraphqlOperationError,
  GraphqlRequestError,
  toErrorCode,
} from './errors';

export const GRAPHQL_ENDPOINT = '/graphql';

/** How the interceptor must treat a request. */
export type AuthMode =
  | { readonly kind: 'public' }
  | { readonly kind: 'session'; readonly token: string | null; readonly epoch: number }
  | { readonly kind: 'token'; readonly token: string };

export const AUTH_MODE = new HttpContextToken<AuthMode>(() => ({ kind: 'public' }));

export interface GraphqlOperation {
  readonly name: string;
  readonly query: string;
}

export type RequestAuth = 'session' | 'public' | { readonly token: string };

export interface ExecuteOptions {
  readonly auth?: RequestAuth;
  /**
   * When true (default for session requests) a response that arrives after the
   * session changed is discarded: the observable completes without emitting, so a
   * stale answer can neither restore data nor raise errors for another session.
   */
  readonly dropStale?: boolean;
}

/**
 * Single entry point to the Rails API. It decodes the response at the network
 * boundary: GraphQL errors are surfaced even when HTTP answers 200, and the data
 * must pass the operation's decoder before the rest of the app sees it.
 */
@Injectable({ providedIn: 'root' })
export class GraphqlClient {
  private readonly http = inject(HttpClient);
  private readonly identity = inject(SessionIdentity);

  execute<TData>(
    operation: GraphqlOperation,
    variables: Record<string, unknown>,
    decode: Decoder<TData>,
    options: ExecuteOptions = {},
  ): Observable<TData> {
    const snapshot = this.identity.snapshot();
    const auth = options.auth ?? 'session';
    const mode: AuthMode =
      auth === 'public'
        ? { kind: 'public' }
        : auth === 'session'
          ? { kind: 'session', token: snapshot.token, epoch: snapshot.epoch }
          : { kind: 'token', token: auth.token };
    const dropStale = options.dropStale ?? auth === 'session';
    const body = { operationName: operation.name, query: operation.query, variables };

    return new Observable<TData>((subscriber) => {
      const isStale = (): boolean => dropStale && this.identity.epoch !== snapshot.epoch;
      const subscription = this.http
        .post<unknown>(GRAPHQL_ENDPOINT, body, {
          context: new HttpContext().set(AUTH_MODE, mode),
        })
        .subscribe({
          next: (response) => {
            if (isStale()) {
              return;
            }
            try {
              subscriber.next(decode(readData(response), operation.name));
            } catch (error: unknown) {
              subscriber.error(normalizeError(error));
            }
          },
          error: (error: unknown) => {
            if (isStale()) {
              subscriber.complete();
              return;
            }
            subscriber.error(normalizeError(error));
          },
          complete: () => subscriber.complete(),
        });
      return () => subscription.unsubscribe();
    });
  }
}

function readDetails(value: unknown): ErrorDetails | null {
  if (!isObject(value)) {
    return null;
  }
  const details: Record<string, readonly string[]> = {};
  for (const [key, entry] of Object.entries(value)) {
    if (Array.isArray(entry)) {
      const items: readonly unknown[] = entry;
      details[key] = items.filter((item): item is string => typeof item === 'string');
    }
  }
  return details;
}

function isTimestamp(value: unknown): value is string {
  return typeof value === 'string' &&
    /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})$/.test(value) &&
    Number.isFinite(Date.parse(value));
}

function readMetadata(code: GraphqlErrorCode, extensions: Record<string, unknown>): GraphqlErrorMetadata {
  const details = extensions['details'];
  if (code === 'DAILY_LIMIT_REACHED' && isObject(details)) {
    const { limit, resetsAt } = details;
    return {
      ...(typeof limit === 'number' && Number.isSafeInteger(limit) && limit > 0 ? { limit } : {}),
      ...(isTimestamp(resetsAt) ? { resetsAt } : {}),
    };
  }

  const sanction = code === 'USER_SANCTIONED' ? details :
    code === 'INAPPROPRIATE_LANGUAGE' ? extensions['sanction'] : undefined;
  const endsAt = isObject(sanction) ? sanction['endsAt'] : undefined;
  return isTimestamp(endsAt) ? { endsAt } : {};
}

function readErrorItem(value: unknown, path: string): GraphqlOperationError {
  const item = readObject(value, path);
  const message = typeof item['message'] === 'string' ? item['message'] : 'GraphQL error';
  const extensions = item['extensions'];
  if (!isObject(extensions)) {
    return new GraphqlOperationError('UNKNOWN', message);
  }
  const code = toErrorCode(extensions['code']);
  return new GraphqlOperationError(code, message, readDetails(extensions['details']), readMetadata(code, extensions));
}

/** Returns `data` or throws the first GraphQL error of the response. */
function readData(response: unknown): unknown {
  const envelope = readObject(response, 'response');
  const rawErrors = envelope['errors'];
  if (rawErrors !== undefined && rawErrors !== null) {
    const errors = readArray(rawErrors, 'response.errors', readErrorItem);
    const [first] = errors;
    if (first !== undefined) {
      throw first;
    }
  }
  const data = envelope['data'];
  if (data === undefined || data === null) {
    throw new ResponseShapeError('response.data', 'object');
  }
  return data;
}

function normalizeError(error: unknown): GraphqlOperationError | GraphqlRequestError {
  if (error instanceof GraphqlOperationError || error instanceof GraphqlRequestError) {
    return error;
  }
  if (error instanceof ResponseShapeError) {
    return new GraphqlRequestError('invalid-response', error.message);
  }
  if (error instanceof HttpErrorResponse) {
    if (error.status === 0) {
      return new GraphqlRequestError('network', 'The server could not be reached');
    }
    // Rails answers 400 for unusable variables with a regular GraphQL error body.
    try {
      readData(error.error);
    } catch (inner: unknown) {
      if (inner instanceof GraphqlOperationError) {
        return inner;
      }
    }
    return new GraphqlRequestError('server', `The server answered HTTP ${error.status}`);
  }
  return new GraphqlRequestError('invalid-response', 'Unexpected failure reading the response');
}
