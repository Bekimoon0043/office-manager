// Luxurycon background worker (Railway service "worker").
//
// Every WORKER_INTERVAL_SECONDS it asks the database to do the time-driven work: fire due
// reminders and escalations, apply routing changes whose start or end time has passed, close
// tasks whose conditions are met and produce the daily reports after the cutoff. All of that
// logic lives in public.worker_tick(); this process only keeps the clock, delivers queued push
// notifications when VAPID keys are set, and carries papers to the language model when the company
// has approved one (worker/assist.mjs). It is safe to restart at any time and to run
// more than one copy: every step is idempotent in the database.
import { createClient } from '@supabase/supabase-js';
import { assist } from './assist.mjs';

const url = process.env.SUPABASE_URL ?? process.env.NEXT_PUBLIC_SUPABASE_URL;
const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
const intervalMs = Math.max(15, Number(process.env.WORKER_INTERVAL_SECONDS ?? 60) || 60) * 1000;
const once = process.argv.includes('--once');
const vapid = { subject: process.env.VAPID_SUBJECT, publicKey: process.env.NEXT_PUBLIC_VAPID_PUBLIC_KEY, privateKey: process.env.VAPID_PRIVATE_KEY };

const log = (level, msg, extra = {}) => console.log(JSON.stringify({ at: new Date().toISOString(), level, msg, ...extra }));

if (!url || !key) {
  log('error', 'NEXT_PUBLIC_SUPABASE_URL (or SUPABASE_URL) and SUPABASE_SERVICE_ROLE_KEY must be set for the worker.');
  process.exit(1);
}

const supabase = createClient(url, key, { auth: { autoRefreshToken: false, persistSession: false } });

let webpush = null;
if (vapid.subject && vapid.publicKey && vapid.privateKey) {
  webpush = (await import('web-push')).default;
  webpush.setVapidDetails(vapid.subject, vapid.publicKey, vapid.privateKey);
  log('info', 'push delivery enabled');
} else {
  log('info', 'push delivery disabled: VAPID keys are not set. Inbox entries are unaffected.');
}

async function tick() {
  const { data, error } = await supabase.rpc('worker_tick');
  if (error) throw new Error(`worker_tick: ${error.message}`);
  if (data?.error) log('error', 'tick reported an error', { error: data.error, run_id: data.run_id });
  else if (data && (data.timers_fired || data.routing_changes || data.tasks_closed || (data.reports ?? []).length)) log('info', 'tick', data);
}

// The check runs in its own call, so a failed or stuck tick cannot hide a missing report run.
async function check() {
  const { data, error } = await supabase.rpc('worker_check');
  if (error) throw new Error(`worker_check: ${error.message}`);
  if (data?.error) log('error', 'report check reported an error', { error: data.error, run_id: data.run_id });
  else if ((data?.checks ?? []).length) log('info', 'report check', data);
}

async function deliverPush() {
  if (!webpush) return;
  const { data, error } = await supabase.rpc('worker_claim_push', { p_limit: 50 });
  if (error) throw new Error(`worker_claim_push: ${error.message}`);
  for (const d of data ?? []) {
    const dead = [];
    let state = 'skipped';
    let lastError = null;
    // an entry that was already read, or a person with no device, needs no push
    if (d.state === 'open' && d.subscriptions.length) {
      const payload = JSON.stringify({ title: 'Luxurycon', body: d.title, tag: d.inbox_item_id });
      let sent = 0;
      for (const s of d.subscriptions) {
        try {
          await webpush.sendNotification({ endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } }, payload, { TTL: 86400 });
          sent += 1;
        } catch (e) {
          if (e?.statusCode === 404 || e?.statusCode === 410) dead.push(s.endpoint);
          else lastError = `${e?.statusCode ?? ''} ${e?.message ?? e}`.trim();
        }
      }
      state = sent > 0 ? 'sent' : lastError ? 'retry' : 'skipped';
    }
    const res = await supabase.rpc('worker_push_result', { p_delivery: d.delivery_id, p_state: state, p_error: lastError, p_dead_endpoints: dead });
    if (res.error) log('error', 'worker_push_result failed', { error: res.error.message });
  }
}

// Runs beside the clock. A slow model never delays a reminder or a report.
let assisting = null;
function startAssist() {
  assisting ??= assist(supabase, log, null, () => stopping)
    .catch((e) => log('error', 'assist step failed', { error: String(e?.message ?? e) }))
    .finally(() => { assisting = null; });
  return assisting;
}

let stopping = false;
let wake = null;
for (const signal of ['SIGTERM', 'SIGINT']) {
  process.on(signal, () => { stopping = true; log('info', `received ${signal}, stopping after the current cycle`); wake?.(); });
}

log('info', 'worker started', { interval_seconds: intervalMs / 1000, once });
let failures = 0;
let lastCheck = 0;
while (!stopping) {
  try {
    let failed = null;
    try { await tick(); } catch (e) { failed = e; }
    if (Date.now() - lastCheck >= 300000) { await check(); lastCheck = Date.now(); }
    if (failed) throw failed;
    await deliverPush();
    const step = startAssist();
    if (once) await step;
    failures = 0;
  } catch (e) {
    failures += 1;
    log('error', 'cycle failed', { error: String(e?.message ?? e), consecutive_failures: failures });
    if (once) process.exit(1);
  }
  if (once) break;
  // back off while the database is unreachable, up to five minutes
  const wait = failures ? Math.min(300000, intervalMs * 2 ** Math.min(failures, 4)) : intervalMs;
  await new Promise((resolve) => { wake = resolve; setTimeout(resolve, wait); });
}
log('info', 'worker stopped');
