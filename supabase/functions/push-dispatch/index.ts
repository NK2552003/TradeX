import { sendFcm } from './fcm.ts';
import { createClient } from 'npm:@supabase/supabase-js@2.49.8';
import webpush from 'npm:web-push@3.6.7';
import { createEdgeRequestLogger, describeError } from '../_shared/logger.ts';
import { timingSafeEqualString } from '../_shared/security.ts';
import { allowedEndpoint, shouldSend } from './policy.ts';

Deno.serve(async (request) => {
  const logger = createEdgeRequestLogger('push-dispatch', request);
  const secret = Deno.env.get('PUSH_DISPATCH_SECRET');
  if (
    request.method !== 'POST' ||
    !secret ||
    !(await timingSafeEqualString(request.headers.get('x-push-secret'), secret))
  ) {
    return logger.finish(new Response('Unauthorized', {status: 401}));
  }
  const publicKey = Deno.env.get('WEB_PUSH_PUBLIC_KEY');
  const privateKey = Deno.env.get('WEB_PUSH_PRIVATE_KEY');
  const subject = Deno.env.get('WEB_PUSH_SUBJECT');
  const webConfigured = !!publicKey && !!privateKey && !!subject;
  if (!webConfigured && !Deno.env.get('FIREBASE_SERVICE_ACCOUNT')) {
    return logger.finish(new Response('Push is not configured', {status: 503}));
  }
  const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
  if (webConfigured) webpush.setVapidDetails(subject!, publicKey!, privateKey!);
  const {data: jobs, error} = await db.rpc('claim_push_deliveries');
  if (error) {
    logger.log('error', 'claim_push_deliveries_failed', describeError(error));
    return logger.finish(new Response('Queue unavailable', {status: 503}));
  }
  const claimedJobs = (jobs ?? []) as Array<{id: string; subscription_id: string; notification_id: string}>;
  if (claimedJobs.length === 0) {
    return logger.finish(Response.json({delivered: 0}), {
      claimed: 0,
      delivered: 0,
      failed: 0,
    });
  }

  // Batch-fetch subscriptions, notifications, and notification preferences in 3
  // queries instead of 4xN serial per-job roundtrips.
  const subIds = Array.from(new Set(claimedJobs.map((j) => j.subscription_id).filter(Boolean)));
  const notifIds = Array.from(new Set(claimedJobs.map((j) => j.notification_id).filter(Boolean)));

  const [subsRes, notifsRes] = await Promise.all([
    subIds.length > 0
      ? db.from('push_subscriptions')
          .select('id,user_id,endpoint,p256dh,auth,utc_offset_minutes')
          .in('id', subIds)
      : Promise.resolve({data: [], error: null}),
    notifIds.length > 0
      ? db.from('notifications')
          .select('id,user_id,type,category,read_at')
          .in('id', notifIds)
      : Promise.resolve({data: [], error: null}),
  ]);
  if (subsRes.error || notifsRes.error) {
    logger.log('error', 'push_batch_lookup_failed', describeError(subsRes.error ?? notifsRes.error));
    return logger.finish(new Response('Queue lookup unavailable', {status: 503}));
  }

  const subById = new Map((subsRes.data ?? []).map((s) => [s.id, s]));
  const notifById = new Map((notifsRes.data ?? []).map((n) => [n.id, n]));
  const userIds = Array.from(new Set((subsRes.data ?? []).map((s) => s.user_id).filter(Boolean)));

  const prefsRes = userIds.length > 0
    ? await db.from('trader_preferences')
        .select('user_id,notification_settings')
        .in('user_id', userIds)
    : {data: [], error: null};
  if (prefsRes.error) {
    logger.log('error', 'push_prefs_lookup_failed', describeError(prefsRes.error));
    return logger.finish(new Response('Preference lookup unavailable', {status: 503}));
  }
  const prefsByUserId = new Map((prefsRes.data ?? []).map((p) => [p.user_id, p.notification_settings ?? {}]));

  let delivered = 0;
  let failed = 0;
  const completedJobIds: string[] = [];
  const deadSubscriptionIds = new Set<string>();

  for (const job of claimedJobs) {
    const sub = subById.get(job.subscription_id);
    const notification = notifById.get(job.notification_id);
    if (!sub || !notification || sub.user_id !== notification.user_id || !(sub.endpoint.startsWith('fcm:') || allowedEndpoint(sub.endpoint))) {
      completedJobIds.push(job.id);
      continue;
    }
    const notifSettings = prefsByUserId.get(sub.user_id) ?? {};
    if (notification.read_at || !shouldSend(notifSettings, notification.type, notification.category, sub.utc_offset_minutes)) {
      completedJobIds.push(job.id);
      continue;
    }
    try {
      if (sub.endpoint.startsWith('fcm:')) {
        await sendFcm(sub.endpoint.slice(4), job.notification_id);
      } else {
        if (!webConfigured) continue;
        await webpush.sendNotification({endpoint: sub.endpoint, keys: {p256dh: sub.p256dh, auth: sub.auth}},
          JSON.stringify({id: job.notification_id}), {TTL: 3600, timeout: 10000});
      }
      completedJobIds.push(job.id);
      delivered++;
    } catch (error) {
      failed++;
      const status = (error as {statusCode?: number}).statusCode;
      logger.log('warn', 'push_delivery_failed', {
        notification_id: job.notification_id,
        channel: sub.endpoint.startsWith('fcm:') ? 'fcm' : 'webpush',
        upstream_status: status,
        ...describeError(error),
      });
      if (status === 404 || status === 410) deadSubscriptionIds.add(sub.id);
      // Transient failures retain their lease and retry, up to six attempts.
    }
  }

  const nowIso = new Date().toISOString();
  await Promise.all([
    completedJobIds.length > 0
      ? db.from('push_deliveries').update({completed_at: nowIso}).in('id', completedJobIds)
      : Promise.resolve(),
    deadSubscriptionIds.size > 0
      ? db.from('push_subscriptions').delete().in('id', Array.from(deadSubscriptionIds))
      : Promise.resolve(),
  ]);

  return logger.finish(Response.json({delivered}), {
    claimed: claimedJobs.length,
    delivered,
    failed,
  });
});
