// Signs in as several seeded people against a running `npm run dev:local` and opens every page
// reachable by links, reporting any page that fails to render.
//   node --env-file=tests/local-stack/.env.stack tests/local-stack/crawl.mjs [key ...]
import { LOCAL_PASSWORD } from './seed.mjs';

const api = process.env.NEXT_PUBLIC_SUPABASE_URL;
const anon = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;
const app = process.env.NEXT_PUBLIC_APP_URL;
const who = process.argv.slice(2).length ? process.argv.slice(2) : ['burook', 'samuel', 'pm', 'eng', 'emp', 'proc', 'rev', 'doc', 'acc', 'keep', 'buy', 'sign', 'ops', 'lead', 'dev'];
const START = ['/', '/tasks', '/tasks/new', '/projects', '/projects?view=potential', '/projects?view=exceptions', '/projects?view=history', '/projects/new',
  '/reports', '/reports?view=logs', '/reports?view=papers', '/reports?view=fixes', '/reports/figures', '/reports/figures?basis=original', '/reports/log', '/results', '/results?view=team', '/inbox', '/inbox?view=done', '/approvals', '/approvals?view=all', '/documents', '/documents?view=ack',
  '/documents?view=mine', '/documents?view=archived', '/documents/new', '/renewals', '/renewals?view=ended', '/custody', '/quality', '/quality?view=closed', '/stock', ...['mine', 'items', 'places', 'deliveries', 'requests', 'moves', 'services', 'counts', 'value'].map((v) => `/stock?view=${v}`), '/stock/scan/unknown-code', '/purchasing', ...['requests', 'sourcing', 'orders', 'shipments', 'money', 'suppliers'].map((v) => `/purchasing?view=${v}`), '/registers', '/registers?view=forms', '/dashboard', '/routing', '/search?q=sample', '/menu', '/security',
  '/contracts', '/contracts?view=events', '/contracts?view=contracts', '/contracts?view=money', '/contracts/new',
  '/office', ...['leave', 'services', 'letters', 'meetings', 'people'].flatMap((v) => [`/office?view=${v}`, `/office?view=${v}&closed=1`]), '/office/calendar', '/office/people/me',
  '/rollout', '/assist', ...['files', 'details', 'next', 'late'].map((v) => `/assist?show=${v}`), '/assist?view=send', '/assist?view=ask', ...['open', 'services', 'model', 'figures'].map((v) => `/assist/service?view=${v}`),
  '/growth', '/growth/templates', '/workshop', '/workshop?view=definitions', '/workshop?view=rates', '/workshop/trace', '/workshop/trace?q=PP-101', '/workshop/trace?q=BR-2', '/products', '/products?view=customers', '/events', '/events?view=organizers', '/bidding', '/bidding?view=accounts', '/bidding?view=rules', '/estate', '/spaces',
  '/admin', '/admin/people', '/admin/exceptions', '/admin/exceptions?view=resolved', '/admin/processes', '/admin/policies', '/admin/audit', '/admin/audit?view=refusals'];
const MAX = 1600;

async function cookieFor(key) {
  const r = await fetch(`${api}/auth/v1/token?grant_type=password`, { method: 'POST', headers: { apikey: anon, 'Content-Type': 'application/json' }, body: JSON.stringify({ email: `${key}@example.test`, password: LOCAL_PASSWORD }) });
  if (!r.ok) throw new Error(`sign-in failed for ${key}: ${r.status}`);
  const value = `base64-${Buffer.from(JSON.stringify(await r.json())).toString('base64url')}`;
  const name = `sb-${new URL(api).hostname.split('.')[0]}-auth-token`;
  const chunks = value.match(/.{1,3180}/g);
  return chunks.length === 1 ? `${name}=${value}` : chunks.map((c, i) => `${name}.${i}=${c}`).join('; ');
}

let failures = 0;
for (const key of who) {
  const cookie = await cookieFor(key);
  const from = new Map(); const seen = new Set(); const queue = [...START]; const bad = []; const counts = {}; const raws = new Map();
  while (queue.length && seen.size < MAX) {
    const path = queue.shift();
    if (seen.has(path)) continue;
    seen.add(path);
    const res = await fetch(app + path, { headers: { cookie }, redirect: 'manual' });
    const body = res.status === 200 ? await res.text() : '';
    // Behind the loading screen the response has already begun as 200, so a redirect or a missing
    // record arrives as a marker in the page instead of a status.
    const digest = (body.match(/data-dgst="([^"]*)"/) ?? body.match(/E\{\\"digest\\":\\"([^"\\]*)\\"/))?.[1] ?? '';
    const [, , to] = digest.startsWith('NEXT_REDIRECT') ? digest.split(';') : [];
    const status = to ? 307 : /;404$/.test(digest) ? 404 : digest ? 500 : res.status;
    counts[status] = (counts[status] ?? 0) + 1;
    const broken = status >= 500 || (status === 200 && /This page could not be loaded|Application error/.test(body));
    const loginBounce = status >= 300 && status < 400 && /\/login/.test(to ?? res.headers.get('location') ?? '');
    if (broken || loginBounce || status === 404) bad.push(`${status} ${path}${loginBounce ? ' -> login' : ''} (linked from ${from.get(path) ?? 'start list'})`);
    // stored codes such as time_duties must never reach the reader
    const text = body.replace(/<script[\s\S]*?<\/script>|<style[\s\S]*?<\/style>/g, ' ').replace(/<[^>]+>/g, ' ');
    for (const raw of new Set(text.match(/(?<![\w@./-])[a-z]+(?:_[a-z0-9]+)+(?![\w.])|\[\s*(?:"|&quot;)|(?:"|&quot;)\s*\]|\[\]|\[object |\bundefined\b|\bNaN\b/g) ?? [])) if (!raws.has(raw)) raws.set(raw, path);
    for (const m of body.matchAll(/href="(\/[^"#]*)"/g)) {
      const href = m[1].replace(/&amp;/g, '&');
      if (/^\/(_next|auth|login|icon|manifest|sw\.js|healthz)/.test(href) || /[?&](before|draft|record|from)=/.test(href)) continue;
      // one form and one register page per kind is enough to prove the renderer
      if (/^\/forms\//.test(href) && [...seen, ...queue].filter((p) => p.startsWith('/forms/')).length >= 12) continue;
      if (!seen.has(href) && !queue.includes(href)) { queue.push(href); from.set(href, path); }
    }
  }
  failures += bad.length;
  if (raws.size) console.log(`${key}: raw codes on screen: ${[...raws].map(([r, p]) => `${r} (${p})`).join(', ')}`);
  console.log(`${key}: ${seen.size} pages, statuses ${JSON.stringify(counts)}${bad.length ? `\n  PROBLEMS:\n  ${bad.join('\n  ')}` : ', no problems'}`);
}
process.exit(failures ? 1 : 0);
