// Editor-only TypeScript ambient declarations for Supabase Edge Functions
// (Deno runtime). Deno CLI ignores tsconfig.json and uses its native runtime
// types during `deno check`, `deno test`, and `supabase functions deploy`.

interface ImportMeta {
  readonly main: boolean;
  readonly url: string;
}

declare namespace Deno {
  const env: {
    get(key: string): string | undefined;
    set(key: string, value: string): void;
    toObject(): Record<string, string>;
  };

  function serve(
    handler: (
      req: Request,
      info?: Record<string, unknown>,
    ) => Response | Promise<Response>,
  ): void;

  function test(
    name: string,
    fn: () => void | Promise<void>,
  ): void;
}

declare module 'https://esm.sh/@supabase/supabase-js@2' {
  // deno-lint-ignore no-explicit-any
  export function createClient(url: string, key: string, options?: Record<string, unknown>): any;
}

declare module 'npm:@supabase/supabase-js@2.118.0' {
  // deno-lint-ignore no-explicit-any
  export function createClient(url: string, key: string, options?: Record<string, unknown>): any;
}

declare module 'npm:@supabase/supabase-js@2.49.8' {
  // deno-lint-ignore no-explicit-any
  export function createClient(url: string, key: string, options?: Record<string, unknown>): any;
}

declare module 'npm:jose@5.9.6' {
  // deno-lint-ignore no-explicit-any
  export function importPKCS8(pkcs8: string, alg: string): Promise<any>;
  export class SignJWT {
    constructor(payload: Record<string, unknown>);
    setProtectedHeader(header: Record<string, unknown>): this;
    setIssuedAt(input?: number): this;
    setExpirationTime(input: number | string): this;
    setIssuer(issuer: string): this;
    setAudience(audience: string | string[]): this;
    // deno-lint-ignore no-explicit-any
    sign(key: any): Promise<string>;
  }
}

declare module 'npm:web-push@3.6.7' {
  // deno-lint-ignore no-explicit-any
  const webpush: any;
  export default webpush;
}

declare module 'jsr:@std/assert@1' {
  export function assert(expr: unknown, msg?: string): asserts expr;
  export function assertEquals<T>(actual: T, expected: T, msg?: string): void;
  export function assertMatch(actual: string, expected: RegExp, msg?: string): void;
  export function assertStringIncludes(actual: string, expected: string, msg?: string): void;
}
