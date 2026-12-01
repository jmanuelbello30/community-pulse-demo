export const NOTE_MAX_LENGTH = 500;
export const REASON_MAX_LENGTH = 500;

/** Length as the backend counts it: Unicode characters after trimming. */
export function countChars(text: string): number {
  return Array.from(text.trim()).length;
}

export type FieldProblem = 'blank' | 'too_long';

export function noteProblem(note: string, required = false): FieldProblem | null {
  const length = countChars(note);
  if (required && length === 0) {
    return 'blank';
  }
  return length > NOTE_MAX_LENGTH ? 'too_long' : null;
}

export function reasonProblem(reason: string): FieldProblem | null {
  const length = countChars(reason);
  if (length === 0) {
    return 'blank';
  }
  return length > REASON_MAX_LENGTH ? 'too_long' : null;
}
