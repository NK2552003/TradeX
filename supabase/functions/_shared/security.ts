export class BodyTooLargeError extends Error {
  constructor(message = 'Request body exceeds allowed limit.') {
    super(message);
    this.name = 'BodyTooLargeError';
  }
}

/**
 * Reads a request body as UTF-8 text while strictly enforcing [maxBytes]
 * during streaming so oversized chunked requests cannot exhaust memory.
 */
export async function readBoundedText(
  request: Request,
  maxBytes: number,
): Promise<string> {
  const contentLength = request.headers.get('content-length');
  if (contentLength) {
    const declared = Number.parseInt(contentLength, 10);
    if (Number.isFinite(declared) && declared > maxBytes) {
      throw new BodyTooLargeError(`Request body exceeds ${maxBytes} bytes limit.`);
    }
  }
  if (!request.body) {
    return '';
  }
  const reader = request.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      if (value) {
        total += value.byteLength;
        if (total > maxBytes) {
          throw new BodyTooLargeError(`Request body exceeds ${maxBytes} bytes limit.`);
        }
        chunks.push(value);
      }
    }
  } finally {
    try {
      reader.releaseLock();
    } catch {
      // Ignore already-released reader.
    }
  }
  const combined = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    combined.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return new TextDecoder().decode(combined);
}

/**
 * Reads and parses a bounded JSON object body.
 */
export async function readBoundedJson(
  request: Request,
  maxBytes: number,
): Promise<Record<string, unknown>> {
  const raw = await readBoundedText(request, maxBytes);
  const parsed = JSON.parse(raw);
  if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
    throw new Error('Expected JSON object payload.');
  }
  return parsed as Record<string, unknown>;
}

/**
 * Constant-time string comparison using SHA-256 digests so comparison duration
 * never leaks secret length or prefix matches.
 */
export async function timingSafeEqualString(
  received: string | null | undefined,
  expected: string | null | undefined,
): Promise<boolean> {
  if (typeof received !== 'string' || typeof expected !== 'string') {
    return false;
  }
  if (expected.length === 0) return false;
  const encoder = new TextEncoder();
  const [aHash, bHash] = await Promise.all([
    crypto.subtle.digest('SHA-256', encoder.encode(received)),
    crypto.subtle.digest('SHA-256', encoder.encode(expected)),
  ]);
  const aBytes = new Uint8Array(aHash);
  const bBytes = new Uint8Array(bHash);
  let diff = aBytes.length ^ bBytes.length;
  for (let i = 0; i < aBytes.length; i++) {
    diff |= aBytes[i] ^ bBytes[i];
  }
  return diff === 0;
}
