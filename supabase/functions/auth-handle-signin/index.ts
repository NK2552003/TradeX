import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { corsPreflightResponse, withCorsHeaders } from '../_shared/cors.ts';
import { createEdgeRequestLogger } from '../_shared/logger.ts';
import { BodyTooLargeError, readBoundedJson } from '../_shared/security.ts';

const MAX_BODY_BYTES = 4096;
const HANDLE_PATTERN = /^@?[a-zA-Z0-9_.-]{2,40}$/;
const RATE_LIMIT_WINDOW_MS = 60_000;
const RATE_LIMIT_MAX_PER_KEY = 12;
const rateBuckets = new Map<string, { count: number; resetAt: number }>();

function isRateLimited(key: string): boolean {
  const now = Date.now();
  const existing = rateBuckets.get(key);
  if (!existing || existing.resetAt <= now) {
    rateBuckets.set(key, { count: 1, resetAt: now + RATE_LIMIT_WINDOW_MS });
    if (rateBuckets.size > 4096) {
      for (const [k, v] of rateBuckets) {
        if (v.resetAt <= now) rateBuckets.delete(k);
      }
    }
    return false;
  }
  existing.count += 1;
  return existing.count > RATE_LIMIT_MAX_PER_KEY;
}

function clientIpKey(req: Request): string {
  const forwarded = req.headers.get('cf-connecting-ip') ??
    req.headers.get('x-forwarded-for')?.split(',')[0] ??
    'unknown';
  return forwarded.trim().slice(0, 64) || 'unknown';
}

export function normalizeHandleCandidates(raw: string): {
  valid: boolean;
  bare: string;
  prefixed: string;
} {
  const trimmed = raw.trim();
  if (!HANDLE_PATTERN.test(trimmed)) {
    return { valid: false, bare: '', prefixed: '' };
  }
  const bare = trimmed.replace(/^@+/, '').toLowerCase();
  if (bare.length < 2 || bare.length > 39) {
    return { valid: false, bare: '', prefixed: '' };
  }
  return { valid: true, bare, prefixed: `@${bare}` };
}

function jsonResponse(
  req: Request,
  body: Record<string, unknown>,
  status: number,
): Response {
  return withCorsHeaders(
    req,
    new Response(JSON.stringify(body), {
      status,
      headers: {
        'Content-Type': 'application/json',
        'Cache-Control': 'no-store',
      },
    }),
  );
}

if (import.meta.main) {
  Deno.serve(async (req: Request) => {
    const logger = createEdgeRequestLogger('auth-handle-signin', req);

    if (req.method === 'OPTIONS') {
      return logger.finish(corsPreflightResponse(req));
    }
    if (req.method !== 'POST') {
      return logger.finish(
        jsonResponse(req, { error: 'Method not allowed.' }, 405),
      );
    }

    let payload: Record<string, unknown>;
    try {
      payload = await readBoundedJson(req, MAX_BODY_BYTES);
    } catch (err) {
      if (err instanceof BodyTooLargeError) {
        return logger.finish(jsonResponse(req, { error: err.message }, 413));
      }
      return logger.finish(
        jsonResponse(req, { error: 'Invalid JSON request body.' }, 400),
      );
    }

    const rawHandle = typeof payload.handle === 'string' ? payload.handle : '';
    const password = typeof payload.password === 'string'
      ? payload.password
      : '';
    const parsed = normalizeHandleCandidates(rawHandle);

    if (!parsed.valid || password.length === 0 || password.length > 256) {
      return logger.finish(
        jsonResponse(req, { error: 'Invalid login credentials.' }, 401),
      );
    }

    const ip = clientIpKey(req);
    if (
      isRateLimited(`ip:${ip}`) ||
      isRateLimited(`handle:${parsed.bare}`)
    ) {
      return logger.finish(
        jsonResponse(
          req,
          { error: 'Too many sign-in attempts. Please wait a minute and try again.' },
          429,
        ),
      );
    }

    const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? '';
    const anonKey = Deno.env.get('SUPABASE_ANON_KEY') ?? '';
    const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
    if (!supabaseUrl || !anonKey || !serviceRoleKey) {
      return logger.finish(
        jsonResponse(req, { error: 'Authentication service misconfigured.' }, 503),
      );
    }

    const admin = createClient(supabaseUrl, serviceRoleKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    });

    // Resolve handle -> email strictly server-side using exact lower-case lookup.
    // Never reveal whether the handle exists or leak the email on failure.
    const { data: profile, error: lookupError } = await admin
      .from('profiles')
      .select('id, email')
      .or(`handle.ilike.${parsed.prefixed},handle.ilike.${parsed.bare}`)
      .limit(1)
      .maybeSingle();

    const email = typeof profile?.email === 'string'
      ? profile.email.trim().toLowerCase()
      : '';

    if (lookupError || !email || !email.includes('@')) {
      return logger.finish(
        jsonResponse(req, { error: 'Invalid login credentials.' }, 401),
      );
    }

    // Authenticate directly against Supabase Auth password grant using the
    // server-resolved email so credentials are verified by GoTrue without
    // disclosing the email to an unauthenticated caller.
    let tokenRes: Response;
    try {
      tokenRes = await fetch(
        `${supabaseUrl}/auth/v1/token?grant_type=password`,
        {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            apikey: anonKey,
            Authorization: `Bearer ${anonKey}`,
          },
          body: JSON.stringify({ email, password }),
        },
      );
    } catch {
      return logger.finish(
        jsonResponse(req, { error: 'Authentication service unavailable.' }, 503),
      );
    }

    const tokenBody = await tokenRes.json().catch(() => ({})) as Record<
      string,
      unknown
    >;

    if (!tokenRes.ok) {
      const code = String(
        tokenBody.error_code ?? tokenBody.code ?? tokenBody.error ?? '',
      ).toLowerCase();
      if (code.includes('email_not_confirmed')) {
        return logger.finish(
          jsonResponse(
            req,
            {
              error_code: 'email_not_confirmed',
              error: 'Please verify your email address before signing in.',
            },
            401,
          ),
        );
      }
      return logger.finish(
        jsonResponse(req, { error: 'Invalid login credentials.' }, 401),
      );
    }

    const accessToken = typeof tokenBody.access_token === 'string'
      ? tokenBody.access_token
      : '';
    const refreshToken = typeof tokenBody.refresh_token === 'string'
      ? tokenBody.refresh_token
      : '';
    if (!accessToken || !refreshToken) {
      return logger.finish(
        jsonResponse(req, { error: 'Authentication failed.' }, 502),
      );
    }

    return logger.finish(
      jsonResponse(
        req,
        {
          access_token: accessToken,
          refresh_token: refreshToken,
          expires_in: tokenBody.expires_in ?? 3600,
          token_type: tokenBody.token_type ?? 'bearer',
        },
        200,
      ),
    );
  });
}
