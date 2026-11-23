import { GraphqlOperationError, GraphqlRequestError } from './errors';

/** What the user needs to know about a failed read, independent of the screen. */
export type FailureKind = 'forbidden' | 'not-found' | 'invalid-period' | 'invalid-pagination' | 'connection' | 'unexpected';

export function describeFailure(error: unknown): FailureKind {
  if (error instanceof GraphqlOperationError) {
    switch (error.code) {
      case 'FORBIDDEN':
        return 'forbidden';
      case 'NOT_FOUND':
        return 'not-found';
      case 'INVALID_PERIOD':
        return 'invalid-period';
      case 'INVALID_PAGINATION':
        return 'invalid-pagination';
      default:
        return 'unexpected';
    }
  }
  if (error instanceof GraphqlRequestError) {
    return error.kind === 'invalid-response' ? 'unexpected' : 'connection';
  }
  return 'unexpected';
}
