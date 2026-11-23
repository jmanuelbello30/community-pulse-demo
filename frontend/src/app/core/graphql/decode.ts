// Runtime checks for data coming from the network. HttpClient<T> does not validate
// anything at runtime, so every operation decodes `unknown` with these helpers.

export type JsonObject = Record<string, unknown>;

export class ResponseShapeError extends Error {
  constructor(path: string, expected: string) {
    super(`Unexpected response shape at ${path}: expected ${expected}`);
    this.name = 'ResponseShapeError';
  }
}

export type Decoder<T> = (value: unknown, path: string) => T;

export function nullable<T>(decoder: Decoder<T>): Decoder<T | null> {
  return (value, path) => (value === null ? null : decoder(value, path));
}

export function isObject(value: unknown): value is JsonObject {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

export function readObject(value: unknown, path: string): JsonObject {
  if (!isObject(value)) {
    throw new ResponseShapeError(path, 'object');
  }
  return value;
}

export function readString(value: unknown, path: string): string {
  if (typeof value !== 'string') {
    throw new ResponseShapeError(path, 'string');
  }
  return value;
}

export function readNullableString(value: unknown, path: string): string | null {
  return value === null ? null : readString(value, path);
}

export function readInt(value: unknown, path: string): number {
  if (typeof value !== 'number' || !Number.isInteger(value)) {
    throw new ResponseShapeError(path, 'integer');
  }
  return value;
}

export function readBoolean(value: unknown, path: string): boolean {
  if (typeof value !== 'boolean') {
    throw new ResponseShapeError(path, 'boolean');
  }
  return value;
}

export function readArray<T>(value: unknown, path: string, item: Decoder<T>): T[] {
  if (!Array.isArray(value)) {
    throw new ResponseShapeError(path, 'array');
  }
  const items: readonly unknown[] = value;
  return items.map((entry, index) => item(entry, `${path}[${index}]`));
}

export function readLiteral<T extends string>(
  value: unknown,
  path: string,
  allowed: readonly T[],
): T {
  const text = readString(value, path);
  const match = allowed.find((candidate) => candidate === text);
  if (match === undefined) {
    throw new ResponseShapeError(path, `one of ${allowed.join(', ')}`);
  }
  return match;
}

/** Calendar day as sent by the ISO8601Date scalar (YYYY-MM-DD). */
export function readIsoDate(value: unknown, path: string): string {
  const text = readString(value, path);
  if (!/^\d{4}-\d{2}-\d{2}$/.test(text)) {
    throw new ResponseShapeError(path, 'YYYY-MM-DD date');
  }
  return text;
}

/** Instant as sent by the ISO8601DateTime scalar. */
export function readIsoDateTime(value: unknown, path: string): string {
  const text = readString(value, path);
  if (Number.isNaN(Date.parse(text))) {
    throw new ResponseShapeError(path, 'ISO 8601 date-time');
  }
  return text;
}

/** Reads `object[key]` through `decoder`, reporting the full path on failure. */
export function prop<T>(object: JsonObject, key: string, path: string, decoder: Decoder<T>): T {
  return decoder(object[key], `${path}.${key}`);
}
