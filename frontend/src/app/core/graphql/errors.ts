export const GRAPHQL_ERROR_CODES = [
  'UNAUTHENTICATED',
  'INVALID_CREDENTIALS',
  'FORBIDDEN',
  'NOT_FOUND',
  'INVALID_PERIOD',
  'VALIDATION_ERROR',
  'INVALID_VARIABLES',
  'UNKNOWN',
] as const;

export type GraphqlErrorCode = (typeof GRAPHQL_ERROR_CODES)[number];

/** The server answered, and the answer was an error defined by the API contract. */
export class GraphqlOperationError extends Error {
  constructor(
    readonly code: GraphqlErrorCode,
    message: string,
  ) {
    super(message);
    this.name = 'GraphqlOperationError';
  }
}

export type RequestFailureKind = 'network' | 'server' | 'invalid-response';

/** The server could not be reached, failed, or answered with an unusable payload. */
export class GraphqlRequestError extends Error {
  constructor(
    readonly kind: RequestFailureKind,
    message: string,
  ) {
    super(message);
    this.name = 'GraphqlRequestError';
  }
}

export function toErrorCode(value: unknown): GraphqlErrorCode {
  return GRAPHQL_ERROR_CODES.find((code) => code === value) ?? 'UNKNOWN';
}
