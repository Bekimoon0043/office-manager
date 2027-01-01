// The data service of the platform on Railway: one address in front of
//   /auth/v1     logins         GoTrue, the open source login server
//   /rest/v1     records        PostgREST, which runs every request under the rules of the database
//   /storage/v1  files          kept on the volume of this service, allowed or refused by the same rules
//   /backup      the whole platform as one file, for the server key only
import { spawn } from 'node:child_process';
import { chownSync, createReadStream, createWriteStream, existsSync, mkdirSync } from 'node:fs';
import { rename, rm, stat, writeFile } from 'node:fs/promises';
import http from 'node:http';
import { join, resolve } from 'node:path';
import { pipeline } from 'node:stream/promises';
import pg from 'pg';
import { createBackup, openBackup, restoreBackup } from './backup.mjs';
import { sign, verify } from './keys.mjs';
import { rolePassword, setup } from './setup.mjs';

const say = (level, text) => console.log(JSON.stringify({ level, time: new Date().toISOString(), text }));
const stop = (text) => { say('error', text); process.exit(1); };

const secret = process.env.JWT_SECRET ?? '', databaseUrl = process.env.DATABASE_URL ?? '';
const port = Number(process.env.PORT ?? 8000), root = process.env.FILES_DIR ?? '/data';
const publicUrl = (process.env.PUBLIC_URL || (process.env.RAILWAY_PUBLIC_DOMAIN ? `https://${process.env.RAILWAY_PUBLIC_DOMAIN}` : `http://localhost:${port}`)).replace(/\/$/, '');
const appUrl = (process.env.APP_URL ?? '').replace(/\/$/, '');
if (secret.length < 32) stop('JWT_SECRET must be set, with at least 32 characters.');
if (!databaseUrl) stop('DATABASE_URL must be set.');
if (!appUrl) stop('APP_URL, the address of the website, must be set.');
if (process.env.RAILWAY_ENVIRONMENT && !process.env.RAILWAY_VOLUME_MOUNT_PATH) stop('This service has no volume. Attach one at /data, or uploaded files are lost at the next deployment.');

// a volume belongs to root when it is new: hand it over, then give up those rights
const files = join(root, 'files');
mkdirSync(files, { recursive: true });
if (process.getuid?.() === 0) {
  for (const d of [root, files]) chownSync(d, 1000, 1000);
  process.initgroups('node', 1000); process.setgid(1000); process.setuid(1000);
}
const filePath = (id) => join(files, id.slice(0, 2), id);

const pool = new pg.Pool({ connectionString: databaseUrl, max: 6 });
pool.on('error', (e) => say('warn', `database connection: ${e.message}`));
const as = (role) => { const u = new URL(databaseUrl); u.username = role; u.password = rolePassword(secret, role); return u; };

// ---- the two servers behind this one ----------------------------------------------------------
const AUTH = 9999, REST = 3001;
const authUrl = as('supabase_auth_admin'); authUrl.searchParams.set('search_path', 'auth');
const authEnv = {
  PATH: process.env.PATH, PORT: String(AUTH), GOTRUE_API_HOST: '127.0.0.1', GOTRUE_API_PORT: String(AUTH), API_EXTERNAL_URL: `${publicUrl}/auth/v1`, GOTRUE_SITE_URL: appUrl,
  GOTRUE_URI_ALLOW_LIST: `${appUrl}/auth/callback*`, GOTRUE_DB_DRIVER: 'postgres', GOTRUE_DB_DATABASE_URL: authUrl.toString(), DATABASE_URL: authUrl.toString(), GOTRUE_DB_MAX_POOL_SIZE: '8',
  GOTRUE_JWT_SECRET: secret, GOTRUE_JWT_EXP: '3600', GOTRUE_JWT_AUD: 'authenticated', GOTRUE_JWT_DEFAULT_GROUP_NAME: 'authenticated', GOTRUE_JWT_ADMIN_ROLES: 'service_role',
  GOTRUE_DISABLE_SIGNUP: 'true', GOTRUE_EXTERNAL_EMAIL_ENABLED: 'true', GOTRUE_PASSWORD_MIN_LENGTH: '10', GOTRUE_MAILER_OTP_EXP: '86400',
  GOTRUE_MFA_TOTP_ENROLL_ENABLED: 'true', GOTRUE_MFA_TOTP_VERIFY_ENABLED: 'true', GOTRUE_LOG_LEVEL: 'warn',
  // "Forgot password" sends mail only when a mail server is set (GOTRUE_SMTP_HOST, _PORT, _USER, _PASS, _ADMIN_EMAIL)
  ...Object.fromEntries(Object.entries(process.env).filter(([k]) => k.startsWith('GOTRUE_SMTP_'))),
};
const restEnv = {
  PATH: process.env.PATH, PGRST_DB_URI: as('authenticator').toString(), PGRST_DB_SCHEMAS: 'public', PGRST_DB_ANON_ROLE: 'anon', PGRST_JWT_SECRET: secret,
  PGRST_SERVER_HOST: '127.0.0.1', PGRST_SERVER_PORT: String(REST), PGRST_DB_MAX_ROWS: '1000', PGRST_DB_POOL: '10', PGRST_OPENAPI_MODE: 'disabled', PGRST_LOG_LEVEL: 'error',
};
const AUTH_BIN = process.env.AUTH_BIN ?? 'auth', REST_BIN = process.env.REST_BIN ?? 'postgrest', AUTH_HOME = process.env.AUTH_HOME ?? '/opt/auth';
const children = new Set();
let closing = false;
function start(name, command, args, env, cwd) {
  const child = spawn(command, args, { env, cwd, stdio: ['ignore', 'inherit', 'inherit'] });
  children.add(child);
  child.on('error', (e) => stop(`${name}: ${e.message}`));
  // the platform is useless with half of it: end, and let Railway start the service again
  child.on('exit', (code) => { children.delete(child); if (!closing) stop(`${name} ended with ${code}.`); });
}
async function stopChildren() {
  closing = true;
  await Promise.all([...children].map((c) => new Promise((done) => { c.on('exit', done); c.kill('SIGTERM'); setTimeout(() => c.kill('SIGKILL'), 8000).unref(); })));
}

// ---- answers ----------------------------------------------------------------------------------
const CORS = {
  'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Methods': 'GET,HEAD,POST,PUT,PATCH,DELETE,OPTIONS', 'Access-Control-Max-Age': '7200',
  'Access-Control-Allow-Headers': 'authorization,apikey,content-type,x-client-info,x-supabase-api-version,x-upsert,cache-control,prefer,range,accept,accept-profile,content-profile,x-retry-count',
  'Access-Control-Expose-Headers': 'content-range,content-disposition,x-supabase-api-version,x-sb-error-code', 'X-Content-Type-Options': 'nosniff',
};
const json = (res, status, body) => { if (res.headersSent) return res.destroy(); res.writeHead(status, { ...CORS, 'Content-Type': 'application/json', 'Cache-Control': 'no-store' }); res.end(JSON.stringify(body)); };
class Refused extends Error { constructor(status, message) { super(message); this.status = status; } }
async function body(req, limit) {
  if (Number(req.headers['content-length'] ?? 0) > limit) throw new Refused(413, 'The file is too large.');
  const chunks = []; let size = 0;
  for await (const c of req) { size += c.length; if (size > limit) throw new Refused(413, 'The file is too large.'); chunks.push(c); }
  return Buffer.concat(chunks);
}
const caller = (req) => verify(secret, (req.headers.authorization ?? '').replace(/^Bearer\s+/i, '') || req.headers.apikey);

const HOP = new Set(['connection', 'keep-alive', 'transfer-encoding', 'upgrade', 'proxy-authorization', 'te', 'trailer', 'host']);
/** Passes a request on. `held` is a body that was already read. */
const pass = (req, res, toPort, path, held) => new Promise((done) => {
  const headers = Object.fromEntries(Object.entries(req.headers).filter(([k]) => !HOP.has(k)));
  if (!headers.authorization && headers.apikey) headers.authorization = `Bearer ${headers.apikey}`;
  if (held) headers['content-length'] = String(held.length);
  else if (!('content-length' in headers) && req.headers['transfer-encoding']) headers['transfer-encoding'] = 'chunked';
  const up = http.request({ host: '127.0.0.1', port: toPort, method: req.method, path, headers }, (r) => {
    const out = Object.fromEntries(Object.entries(r.headers).filter(([k]) => !HOP.has(k) && !k.startsWith('access-control-')));
    res.writeHead(r.statusCode, { ...out, ...CORS });
    pipeline(r, res).catch(() => {}).finally(() => done(r.statusCode));
  });
  up.on('error', () => { json(res, 503, { code: 503, message: 'The data service is starting. Try again in a moment.', msg: 'The data service is starting. Try again in a moment.' }); done(503); });
  if (held) up.end(held); else pipeline(req, up).catch(() => up.destroy());
});

// ---- guessing passwords and codes -------------------------------------------------------------
const WINDOW = 15 * 60_000, TRIES = 10, wrong = new Map();
setInterval(() => { const now = Date.now(); for (const [k, v] of wrong) if (v.until < now) wrong.delete(k); }, 60_000).unref();
async function guarded(req, res, path, key, held) {
  const now = Date.now(), seen = wrong.get(key);
  if (seen && seen.until > now && seen.n >= TRIES) return json(res, 429, { code: 429, error_code: 'over_request_rate_limit', msg: 'Too many wrong attempts. Wait 15 minutes, then try again.' });
  const status = await pass(req, res, AUTH, path, held);
  if (status >= 200 && status < 300) wrong.delete(key);
  else if (status >= 400 && status < 500) { const v = wrong.get(key); wrong.set(key, v && v.until > now ? { n: v.n + 1, until: v.until } : { n: 1, until: now + WINDOW }); }
}
async function auth(req, res, path, url) {
  if (req.method === 'POST' && path === '/token' && url.searchParams.get('grant_type') === 'password') {
    const held = await body(req, 20_000);
    let email = ''; try { email = String(JSON.parse(held).email ?? '').trim().toLowerCase(); } catch { /* the login server answers */ }
    return guarded(req, res, path + url.search, `password:${email}`, held);
  }
  if (req.method === 'POST' && /^\/factors\/[^/]+\/verify$/.test(path)) return guarded(req, res, path, `code:${caller(req)?.sub}`, await body(req, 20_000));
  return pass(req, res, AUTH, path + url.search);
}

// ---- files ------------------------------------------------------------------------------------
/** Runs the query under the database role and the rules of the caller. */
async function asCaller(claims, work) {
  const c = await pool.connect();
  try {
    await c.query('begin');
    await c.query(`select set_config('request.jwt.claims', $1, true)`, [JSON.stringify(claims)]);
    await c.query(`set local role ${claims.role === 'service_role' ? 'service_role' : 'authenticated'}`);
    const r = await work(c);
    await c.query('commit');
    return r;
  } catch (e) { await c.query('rollback').catch(() => {}); throw e; } finally { c.release(); }
}
const place = (key) => { const i = key.indexOf('/'); if (i < 1) throw new Refused(400, 'Unknown file.'); return [key.slice(0, i), key.slice(i + 1)]; };
const visible = (claims, key) => asCaller(claims, async (c) => (await c.query('select id, mime_type from storage.objects where bucket_id = $1 and name = $2', place(key))).rows[0]);

async function upload(req, res, claims, key) {
  const [bucket, name] = place(key);
  const limit = (await pool.query('select file_size_limit from storage.buckets where id = $1', [bucket])).rows[0]?.file_size_limit;
  if (!limit) throw new Refused(404, 'Unknown file.');
  const raw = await body(req, Number(limit) + 100_000);
  let content = raw, type = req.headers['content-type'] ?? 'application/octet-stream';
  if (type.startsWith('multipart/form-data')) {
    const form = await new Response(raw, { headers: { 'content-type': type } }).formData().catch(() => { throw new Refused(400, 'The upload was not complete.'); });
    const file = [...form.values()].find((v) => typeof v !== 'string');
    if (!file) throw new Refused(400, 'The upload has no file.');
    content = Buffer.from(await file.arrayBuffer()); type = file.type || 'application/octet-stream';
  }
  if (content.length > Number(limit)) throw new Refused(413, 'The file is too large.');
  const id = crypto.randomUUID(), to = filePath(id);
  try {
    await asCaller(claims, async (c) => {
      await c.query('insert into storage.objects (id, bucket_id, name, owner, mime_type, size_bytes) values ($1, $2, $3, $4, $5, $6)', [id, bucket, name, claims.sub ?? null, type.split(';')[0].slice(0, 200), content.length]);
      mkdirSync(join(to, '..'), { recursive: true });
      await writeFile(`${to}.part`, content, { flush: true });
      await rename(`${to}.part`, to);
    });
  } catch (e) {
    await Promise.all([rm(to, { force: true }), rm(`${to}.part`, { force: true })]);
    if (e.code === '23505') throw new Refused(409, 'This file already exists.');
    if (e.code === '42501') throw new Refused(403, 'This upload is not allowed.');
    throw e;
  }
  json(res, 200, { Id: id, Key: key });
}

// only these open inside the browser; everything else is saved, so that no upload can run as a page
const SHOWN = /^(application\/pdf|text\/plain|image\/(png|jpe?g|gif|webp|heic|avif)|video\/|audio\/)/;
async function deliver(res, object, name) {
  const path = filePath(object.id), info = await stat(path).catch(() => null);
  if (!info) { say('error', `file ${object.id} is missing on the volume`); throw new Refused(404, 'The file was not found.'); }
  const type = object.mime_type ?? 'application/octet-stream';
  const shown = name === null && SHOWN.test(type);
  res.writeHead(200, {
    ...CORS, 'Content-Type': SHOWN.test(type) ? type : 'application/octet-stream', 'Content-Length': info.size, 'Cache-Control': 'private, no-store',
    ...(shown ? {} : { 'Content-Disposition': `attachment; filename*=UTF-8''${encodeURIComponent(name || 'file')}` }),
  });
  await pipeline(createReadStream(path), res).catch(() => {});
}

async function storage(req, res, path, url) {
  const signed = /^\/object\/sign\/(.+)$/.exec(path)?.[1];
  if (signed && req.method === 'GET') {
    const t = verify(secret, url.searchParams.get('token'));
    if (!t || t.use !== 'file' || t.key !== signed) throw new Refused(400, 'The link is not valid any more. Open the file again.');
    const object = (await pool.query('select id, mime_type from storage.objects where bucket_id = $1 and name = $2', place(signed))).rows[0];
    if (!object) throw new Refused(404, 'The file was not found.');
    return deliver(res, object, url.searchParams.get('download'));
  }
  const claims = caller(req);
  if (claims?.role !== 'authenticated' && claims?.role !== 'service_role') throw new Refused(401, 'Sign in again.');
  if (signed && req.method === 'POST') {
    const asked = Number(JSON.parse(String(await body(req, 5000)) || '{}').expiresIn);
    if (!(await visible(claims, signed))) throw new Refused(404, 'The file was not found.');
    const token = sign(secret, { use: 'file', key: signed, exp: Math.floor(Date.now() / 1000) + Math.min(Math.max(asked || 60, 1), 3600) });
    return json(res, 200, { signedURL: `/object/sign/${signed.split('/').map(encodeURIComponent).join('/')}?token=${token}` });
  }
  const key = /^\/object\/(?:authenticated\/)?(.+)$/.exec(path)?.[1];
  if (key && req.method === 'POST') return upload(req, res, claims, key);
  if (key && req.method === 'GET') {
    const object = await visible(claims, key);
    if (!object) throw new Refused(404, 'The file was not found.');
    return deliver(res, object, null);
  }
  throw new Refused(404, 'Unknown address.');
}

// ---- backup -----------------------------------------------------------------------------------
let copying = false;
async function backup(req, res) {
  if (caller(req)?.role !== 'service_role') throw new Refused(403, 'Not allowed.');
  if (copying) throw new Refused(409, 'A backup is already being made. Try again in a few minutes.');
  copying = true;
  try {
    const stream = await createBackup({ pool, databaseUrl, filePath });
    res.writeHead(200, { 'Content-Type': 'application/x-tar', 'Cache-Control': 'no-store' });
    await pipeline(stream, res);
    say('info', 'backup sent');
  } catch (e) { say('error', `backup: ${e.message}`); if (res.headersSent) res.destroy(); else throw new Refused(500, 'The backup could not be made.'); } finally { copying = false; }
}
async function restore(req, res) {
  if (caller(req)?.role !== 'service_role') throw new Refused(403, 'Not allowed.');
  if (process.env.ALLOW_RESTORE !== 'yes') throw new Refused(403, 'Restoring is switched off. Set ALLOW_RESTORE=yes on the data service first, and remove it afterwards.');
  const path = join(root, 'restore.tar');
  try {
    await pipeline(req, createWriteStream(path));
    await openBackup(path).catch((e) => { throw new Refused(400, e.message); });
    say('warn', 'restoring a backup');
    await stopChildren();
    await pool.end();
    const connect = async (connectionString) => { const c = new pg.Client({ connectionString }); await c.connect(); return c; };
    const made = await restoreBackup({ path, connect, databaseUrl, filePath });
    say('warn', `backup of ${made.made_at} restored`);
    json(res, 200, { ok: true, made_at: made.made_at });
  } finally {
    await rm(path, { force: true });
    if (closing) setTimeout(() => process.exit(1), 500); // started again with the restored records
  }
}

// ---- router -----------------------------------------------------------------------------------
let ready = false;
const server = http.createServer(async (req, res) => {
  try {
    const url = new URL(req.url, 'http://localhost'), path = url.pathname;
    if (req.method === 'OPTIONS') { res.writeHead(204, CORS); return res.end(); }
    if (path === '/healthz') return json(res, ready && !closing ? 200 : 503, { ok: ready && !closing });
    if (!ready || closing) throw new Refused(503, 'The data service is starting. Try again in a moment.');
    if (path.startsWith('/rest/v1/')) return void await pass(req, res, REST, path.slice(8) + url.search);
    if (path.startsWith('/auth/v1/')) return void await auth(req, res, path.slice(8), url);
    if (path.startsWith('/storage/v1/')) return void await storage(req, res, decodeURIComponent(path.slice(11)), url);
    if (path === '/backup' && req.method === 'POST') return void await backup(req, res);
    if (path === '/restore' && req.method === 'PUT') return void await restore(req, res);
    throw new Refused(404, 'Unknown address.');
  } catch (e) {
    if (!(e instanceof Refused)) say('error', `${req.method} ${req.url?.split('?')[0]}: ${e.message}`);
    const status = e instanceof Refused ? e.status : 500, message = e instanceof Refused ? e.message : 'The data service could not do this.';
    json(res, status, { statusCode: String(status), error: 'refused', message });
  }
});
server.requestTimeout = 30 * 60_000;
server.keepAliveTimeout = 120_000;
server.listen(port, '::', () => say('info', `listening on ${port}`));

for (const signal of ['SIGTERM', 'SIGINT']) process.on(signal, async () => { server.close(); await stopChildren(); process.exit(0); });

// ---- start ------------------------------------------------------------------------------------
async function connect() {
  for (let n = 1; ; n += 1) {
    const client = new pg.Client({ connectionString: databaseUrl });
    try { await client.connect(); return client; } catch (e) { if (n >= 30) throw e; say('info', `waiting for the database: ${e.message}`); await new Promise((r) => setTimeout(r, 2000)); }
  }
}
const answers = async (url) => { for (let n = 0; n < 120; n += 1) { const r = await fetch(url).catch(() => null); if (r && r.status < 500) return; await new Promise((x) => setTimeout(x, 500)); } throw new Error(`${url} did not answer.`); };
try {
  const client = await connect();
  const folder = [resolve(import.meta.dirname, 'migrations'), resolve(import.meta.dirname, '..', 'supabase', 'migrations')].find(existsSync);
  await setup(client, {
    secret, folder, log: (t) => say('info', t),
    migrateLogins: () => new Promise((done, fail) => spawn(AUTH_BIN, ['migrate'], { env: authEnv, cwd: AUTH_HOME, stdio: ['ignore', 'inherit', 'inherit'] }).on('error', fail).on('exit', (c) => (c === 0 ? done() : fail(new Error(`login tables: ${c}`))))),
  });
  await client.end();
  start('login server', AUTH_BIN, ['serve'], authEnv, AUTH_HOME);
  start('record server', REST_BIN, [], restEnv, root);
  await Promise.all([answers(`http://127.0.0.1:${AUTH}/health`), answers(`http://127.0.0.1:${REST}/`)]);
  ready = true;
  say('info', 'ready');
} catch (e) { stop(e.message); }
