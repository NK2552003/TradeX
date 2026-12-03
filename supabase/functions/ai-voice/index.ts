import { createClient } from 'npm:@supabase/supabase-js@2.118.0';
import { corsPreflightResponse, withCorsHeaders } from '../_shared/cors.ts';
import { createEdgeRequestLogger, describeError } from '../_shared/logger.ts';
import { AuthCheck, handleVoiceRequest, voiceCorsHeaders } from './voice.ts';

const reply = (status: number, body: Record<string, unknown>) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...voiceCorsHeaders, 'Content-Type': 'application/json' },
  });

export async function handleRequest(request: Request): Promise<Response> {
  if (request.method === 'OPTIONS') {
    return corsPreflightResponse(request);
  }
  const logger = createEdgeRequestLogger('ai-voice', request);
  const url = Deno.env.get('SUPABASE_URL');
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? Deno.env.get('SUPABASE_SECRET_KEY');
  if (!url || !anonKey || !serviceKey) {
    return logger.finish(withCorsHeaders(
      request,
      reply(503, { error: 'Voice AI service is not configured.' }),
    ));
  }

  const authenticate: AuthCheck = async (authorization, action) => {
    const account = createClient(url, anonKey, {
      global: { headers: { Authorization: authorization } },
      auth: { autoRefreshToken: false, persistSession: false },
    });
    const service = createClient(url, serviceKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    });
    const token = authorization.slice(7);
    const { data: userData, error: authError } = await account.auth.getUser(token);
    if (authError || !userData.user) {
      return { ok: false, status: 401, error: 'Sign in required.' };
    }
    const { data: access, error: accessError } = await account.rpc('get_my_admin_access');
    if (accessError || access?.status !== 'active' || access?.features?.ai !== true) {
      return { ok: false, status: 403, error: 'AI voice access is not available for this account.' };
    }
    // Atomically reserve AI quota before invoking billable OpenAI TTS/Whisper APIs.
    const { data: reservation, error: reserveError } = await account.rpc('reserve_ai_request', {
      p_kind: 'completion',
      p_prompt: `voice:${action}`,
      p_thread: null,
      p_persona: 'voice',
    });
    if (reserveError) {
      if (reserveError.code === '42501') {
        return { ok: false, status: 403, error: reserveError.message || 'AI voice access is not available for this account.' };
      }
      if (reserveError.code === 'P0001') {
        return { ok: false, status: 429, error: reserveError.message || 'Monthly AI quota exhausted. Upgrade your plan to continue using AI voice.' };
      }
      return { ok: false, status: 503, error: 'Unable to verify your monthly AI quota right now.' };
    }
    const requestId = typeof reservation?.request_id === 'string' ? reservation.request_id : null;
    return {
      ok: true,
      userId: userData.user.id,
      requestId,
      finish: async (ok, errorMessage) => {
        if (!requestId) return;
        try {
          await service.rpc('finish_ai_request', {
            p_request_id: requestId,
            p_provider: 'openai-voice',
            p_model: action === 'speech' ? 'tts-1' : 'gpt-4o-mini-transcribe',
            p_body: ok ? `voice:${action}:ok` : null,
            p_input_tokens: 0,
            p_output_tokens: 0,
            p_error: ok ? null : (errorMessage ?? 'Voice request failed.').slice(0, 400),
          });
        } catch {
          // Best-effort completion ledger update.
        }
      },
    };
  };

  try {
    const response = await handleVoiceRequest(request, {
      env: (name) => Deno.env.get(name),
      fetch,
      authenticate,
    });
    return logger.finish(withCorsHeaders(request, response));
  } catch (error) {
    logger.log('error', 'unhandled_exception', describeError(error));
    return logger.finish(withCorsHeaders(
      request,
      reply(500, { error: 'Voice request failed.' }),
    ));
  }
}

if (import.meta.main) {
  Deno.serve((request) => handleRequest(request));
}
