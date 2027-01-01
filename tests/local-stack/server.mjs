// Local stand-in for a Supabase project, for trying the application without one.
//
// It serves the parts of the Supabase HTTP API the application uses (Auth, PostgREST, Storage)
// from an in-process PostgreSQL (PGlite) loaded with the real migrations, so every request
// runs under the same roles, grants, policies and commands as production. Data lives in
// memory and is gone when the process stops. It is a test tool: never deploy it.
//
//   npm run dev:local            two managers and four employees with logins (see seed.mjs)
//   npm run dev:local -- --bare  only what the migrations seed: use scripts/bootstrap.mjs first
import http from 'node:http';
import { createHmac, randomBytes, randomUUID, timingSafeEqual } from 'node:crypto';
import { createDb } from '../helpers/db.mjs';
import { seed } from './seed.mjs';

const b64u = (v) => Buffer.from(v).toString('base64url');
const IDENT = /^[a-z_][a-z0-9_]*$/;

const B32 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
const base32 = (buf) => { let bits = ''; for (const b of buf) bits += b.toString(2).padStart(8, '0'); return bits.match(/.{5}/g).map((x) => B32[parseInt(x, 2)]).join(''); };
/** RFC 6238 code for a base32 key, `drift` steps of 30 s from now. */
export function totp(secret, drift = 0) {
  const key = Buffer.from([...secret].map((c) => B32.indexOf(c).toString(2).padStart(5, '0')).join('').match(/.{8}/g).map((x) => parseInt(x, 2)));
  const counter = Buffer.alloc(8); counter.writeBigUInt64BE(BigInt(Math.floor(Date.now() / 30000) + drift));
  const h = createHmac('sha1', key).update(counter).digest(); const o = h[h.length - 1] & 15;
  return String((h.readUInt32BE(o) & 0x7fffffff) % 1e6).padStart(6, '0');
}

export async function startStack({ port = 54321, bare = false } = {}) {
  const secret = randomBytes(32);
  const sign = (claims) => {
    const body = `${b64u(JSON.stringify({ alg: 'HS256', typ: 'JWT' }))}.${b64u(JSON.stringify(claims))}`;
    return `${body}.${createHmac('sha256', secret).update(body).digest('base64url')}`;
  };
  const verify = (token) => {
    const [h, p, s] = String(token ?? '').split('.');
    if (!h || !p || !s) return null;
    const expect = createHmac('sha256', secret).update(`${h}.${p}`).digest();
    const got = Buffer.from(s, 'base64url');
    if (got.length !== expect.length || !timingSafeEqual(got, expect)) return null;
    const claims = JSON.parse(Buffer.from(p, 'base64url').toString());
    return claims.exp && claims.exp < Date.now() / 1000 ? null : claims;
  };
  const farFuture = Math.floor(Date.now() / 1000) + 10 * 365 * 86400;
  const anonKey = sign({ role: 'anon', iss: 'local-stack', exp: farFuture });
  const serviceKey = sign({ role: 'service_role', iss: 'local-stack', exp: farFuture });

  const db = await createDb();
  const users = new Map();      // auth user id -> { id, email, password, created_at }
  const refresh = new Map();    // refresh token -> user id
  const links = new Map();      // token hash -> { userId, type }
  const blobs = new Map();      // "bucket/path" -> { body, type }
  const signedUrls = new Map(); // token -> "bucket/path"
  const byEmail = (email) => [...users.values()].find((u) => u.email === String(email ?? '').toLowerCase());

  if (!bare) await seed(db, users, blobs);

  const userJson = (u) => ({
    id: u.id, aud: 'authenticated', role: 'authenticated', email: u.email, email_confirmed_at: u.created_at, phone: '',
    app_metadata: { provider: 'email', providers: ['email'] }, user_metadata: {}, identities: [], created_at: u.created_at, updated_at: u.created_at,
    factors: (u.factors ?? []).map(({ id, status }) => ({ id, status, factor_type: 'totp', friendly_name: 'Authenticator app', created_at: u.created_at, updated_at: u.created_at })),
  });
  const session = (u, aal = 'aal1') => {
    const now = Math.floor(Date.now() / 1000);
    const rt = randomBytes(24).toString('base64url');
    refresh.set(rt, { id: u.id, aal });
    return {
      access_token: sign({ sub: u.id, role: 'authenticated', aud: 'authenticated', email: u.email, iat: now, exp: now + 3600, session_id: randomUUID(), aal, amr: [{ method: 'password', timestamp: now }, ...(aal === 'aal2' ? [{ method: 'totp', timestamp: now }] : [])] }),
      token_type: 'bearer', expires_in: 3600, expires_at: now + 3600, refresh_token: rt, user: userJson(u),
    };
  };

  /** Run fn in a transaction as the database role of the caller, like PostgREST does. */
  const asCaller = (claims, fn) => db.session(claims.role, claims.role === 'authenticated' ? claims.sub : null, fn, { aal: claims.aal ?? 'aal1' });

  const send = (res, status, body, headers = {}) => {
    const payload = body === undefined ? '' : typeof body === 'string' || Buffer.isBuffer(body) ? body : JSON.stringify(body);
    res.writeHead(status, {
      'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': '*', 'Access-Control-Allow-Methods': 'GET,POST,PUT,PATCH,DELETE,HEAD,OPTIONS',
      'Access-Control-Expose-Headers': 'Content-Range', ...(body === undefined || typeof body === 'string' || Buffer.isBuffer(body) ? {} : { 'Content-Type': 'application/json' }), ...headers,
    });
    res.end(res.req.method === 'HEAD' ? undefined : payload);
  };
  const dbError = (res, e) => send(res, e.code === '42501' ? 403 : 400, { code: e.code ?? 'P0001', message: e.message, details: e.detail ?? null, hint: e.hint ?? null });
  const readBody = (req) => new Promise((resolve, reject) => {
    const chunks = []; req.on('data', (c) => chunks.push(c)); req.on('end', () => resolve(Buffer.concat(chunks))); req.on('error', reject);
  });

  // ---- PostgREST ------------------------------------------------------------------------------
  const splitTop = (s) => {
    const out = []; let depth = 0; let cur = '';
    for (const ch of s) {
      if (ch === '(') depth++; if (ch === ')') depth--;
      if (ch === ',' && depth === 0) { out.push(cur); cur = ''; } else cur += ch;
    }
    if (cur) out.push(cur);
    return out.map((x) => x.trim()).filter(Boolean);
  };
  const ident = (v) => { if (!IDENT.test(v)) throw Object.assign(new Error(`Invalid identifier: ${v}`), { code: 'PGRST100' }); return `"${v}"`; };

  function condition(col, expr, params) {
    let negate = false;
    let rest = expr;
    if (rest.startsWith('not.')) { negate = true; rest = rest.slice(4); }
    const dot = rest.indexOf('.');
    const op = rest.slice(0, dot);
    const val = rest.slice(dot + 1);
    const c = ident(col);
    let sql;
    const p = (v) => { params.push(v); return `$${params.length}`; };
    if (op === 'is') sql = val === 'null' ? `${c} is null` : `${c} is ${val === 'true' ? 'true' : 'false'}`;
    else if (op === 'in') {
      const items = val.replace(/^\(|\)$/g, '').split(',').map((x) => x.replace(/^"|"$/g, '')).filter((x) => x !== '');
      sql = items.length ? `${c}::text in (${items.map((x) => p(x)).join(', ')})` : 'false';
    } else if (op === 'like' || op === 'ilike') sql = `${c}::text ${op} ${p(val.replace(/\*/g, '%'))}`;
    else {
      const sym = { eq: '=', neq: '<>', gt: '>', gte: '>=', lt: '<', lte: '<=' }[op];
      if (!sym) throw Object.assign(new Error(`Unsupported filter: ${op}`), { code: 'PGRST100' });
      sql = `${c} ${sym} ${p(val)}`;
    }
    return negate ? `not (${sql})` : sql;
  }

  async function restSelect(req, res, claims, table, query) {
    const params = [];
    const where = [];
    const base = `public.${ident(table)}`;
    const cols = [];
    for (const item of splitTop(query.get('select') ?? '*')) {
      const embed = item.match(/^([a-z_]+)(!inner)?\((.*)\)$/);
      if (item === '*') cols.push('t.*');
      else if (embed) {
        const [, rel, inner, inside] = embed;
        const fk = (await db.one(
          `select a.attname as col, fa.attname as ref from pg_constraint c
             join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
             join pg_attribute fa on fa.attrelid = c.confrelid and fa.attnum = c.confkey[1]
            where c.contype = 'f' and c.conrelid = $1::regclass and c.confrelid = $2::regclass limit 1`, [`public.${table}`, `public.${rel}`]));
        if (!fk) throw Object.assign(new Error(`No relationship between ${table} and ${rel}`), { code: 'PGRST200' });
        const join = `e.${ident(fk.ref)} = t.${ident(fk.col)}`;
        cols.push(`(select to_jsonb(x) from (select ${splitTop(inside).map((c) => `e.${ident(c)}`).join(', ')} from public.${ident(rel)} e where ${join}) x) as ${ident(rel)}`);
        if (inner) where.push(`exists (select 1 from public.${ident(rel)} e where ${join})`);
      } else {
        const [a, b] = item.split(':');
        cols.push(b ? `t.${ident(b)} as ${ident(a)}` : `t.${ident(a)}`);
      }
    }
    for (const [key, value] of query) {
      if (['select', 'order', 'limit', 'offset'].includes(key)) continue;
      if (key === 'or') where.push(`(${splitTop(value.replace(/^\(|\)$/g, '')).map((part) => { const i = part.indexOf('.'); return condition(part.slice(0, i), part.slice(i + 1), params); }).join(' or ')})`);
      else where.push(condition(key, value, params).replace(/^(not \()?"/, (m) => m.replace('"', 't."')));
    }
    const order = (query.get('order') ?? '').split(',').filter(Boolean).map((o) => {
      const [c, ...mods] = o.split('.');
      return `t.${ident(c)} ${mods.includes('desc') ? 'desc' : 'asc'}${mods.includes('nullsfirst') ? ' nulls first' : mods.includes('nullslast') ? ' nulls last' : ''}`;
    });
    const tail = `${where.length ? ` where ${where.join(' and ')}` : ''}`;
    const limit = /^\d+$/.test(query.get('limit') ?? '') ? ` limit ${query.get('limit')}` : '';
    const offset = /^\d+$/.test(query.get('offset') ?? '') ? ` offset ${query.get('offset')}` : '';
    const wantCount = /count=exact/.test(req.headers.prefer ?? '');
    const out = await asCaller(claims, async (tx) => {
      const count = wantCount ? Number((await tx.query(`select count(*) as n from ${base} t${tail}`, params)).rows[0].n) : null;
      if (req.method === 'HEAD') return { rows: [], count };
      const r = await tx.query(`select coalesce(jsonb_agg(to_jsonb(q)), '[]'::jsonb) as rows from (select ${cols.join(', ')} from ${base} t${tail}${order.length ? ` order by ${order.join(', ')}` : ''}${limit}${offset}) q`, params);
      return { rows: r.rows[0].rows, count };
    });
    const headers = { 'Content-Range': `${out.rows.length ? `0-${out.rows.length - 1}` : '*'}/${out.count ?? '*'}` };
    if ((req.headers.accept ?? '').includes('vnd.pgrst.object')) {
      if (out.rows.length !== 1) return send(res, 406, { code: 'PGRST116', message: 'JSON object requested, multiple (or no) rows returned', details: `The result contains ${out.rows.length} rows`, hint: null }, headers);
      return send(res, 200, out.rows[0], headers);
    }
    return send(res, 200, out.rows, headers);
  }

  async function restRpc(res, claims, fn, args) {
    const names = Object.keys(args ?? {});
    for (const n of [fn, ...names]) ident(n);
    // like PostgREST, a JSON list becomes a Postgres array where the function takes one
    const lists = names.some((k) => Array.isArray(args[k])) ? (await db.q(`select p.proargnames[i] as name from pg_proc p, generate_subscripts(p.proargnames, 1) i where p.pronamespace = 'public'::regnamespace and p.proname = $1 and format_type(p.proargtypes[i - 1], null) like '%[]'`, [fn])).map((x) => x.name) : [];
    const literal = (a) => `{${a.map((x) => (x === null ? 'NULL' : `"${String(x).replace(/(["\\])/g, '\\$1')}"`)).join(',')}}`;
    const values = names.map((k) => (lists.includes(k) && Array.isArray(args[k]) ? literal(args[k]) : args[k] !== null && typeof args[k] === 'object' ? JSON.stringify(args[k]) : args[k]));
    const r = await asCaller(claims, (tx) => tx.query(`select public.${fn}(${names.map((n, i) => `${n} => $${i + 1}`).join(', ')}) as r`, values));
    const value = r.rows[0]?.r;
    return value === '' || value === undefined ? send(res, 204) : typeof value === 'string' ? send(res, 200, JSON.stringify(value), { 'Content-Type': 'application/json' }) : send(res, 200, value ?? null);
  }

  // ---- request router -------------------------------------------------------------------------
  const server = http.createServer(async (req, res) => {
    const url = new URL(req.url, `http://${req.headers.host}`);
    const path = decodeURIComponent(url.pathname);
    try {
      if (req.method === 'OPTIONS') return send(res, 204);
      const bearer = (req.headers.authorization ?? '').replace(/^Bearer\s+/i, '') || req.headers.apikey;
      const claims = verify(bearer);
      const raw = ['POST', 'PUT', 'PATCH'].includes(req.method) ? await readBody(req) : Buffer.alloc(0);
      const json = () => { try { return raw.length ? JSON.parse(raw.toString()) : {}; } catch { return {}; } };

      // signed file download needs no key: the token is the entitlement
      if (req.method === 'GET' && path.startsWith('/storage/v1/object/sign/')) {
        const key = signedUrls.get(url.searchParams.get('token') ?? '');
        const blob = key && key === path.slice('/storage/v1/object/sign/'.length) ? blobs.get(key) : null;
        if (!blob) return send(res, 400, { statusCode: '400', error: 'InvalidJWT', message: 'The link is not valid.' });
        const name = url.searchParams.get('download');
        return send(res, 200, blob.body, { 'Content-Type': blob.type, ...(name ? { 'Content-Disposition': `attachment; filename="${encodeURIComponent(name)}"` } : {}) });
      }
      if (!claims) return send(res, 401, { code: 401, error_code: 'no_authorization', msg: 'Invalid or missing API key', message: 'Invalid or missing API key' });

      // ---- Auth -------------------------------------------------------------------------------
      if (path === '/auth/v1/token' && req.method === 'POST') {
        const body = json();
        if (url.searchParams.get('grant_type') === 'password') {
          const u = byEmail(body.email);
          if (!u || !u.password || u.password !== body.password) return send(res, 400, { code: 400, error_code: 'invalid_credentials', msg: 'Invalid login credentials' });
          return send(res, 200, session(u));
        }
        const held = refresh.get(body.refresh_token);
        if (!held || !users.has(held.id)) return send(res, 400, { code: 400, error_code: 'refresh_token_not_found', msg: 'Invalid Refresh Token: Refresh Token Not Found' });
        refresh.delete(body.refresh_token);
        return send(res, 200, session(users.get(held.id), held.aal));
      }
      if (path === '/auth/v1/user') {
        const u = claims.role === 'authenticated' ? users.get(claims.sub) : null;
        if (!u) return send(res, 403, { code: 403, error_code: 'bad_jwt', msg: 'invalid claim: missing sub claim' });
        if (req.method === 'PUT') { const body = json(); if (body.password) u.password = String(body.password); }
        return send(res, 200, userJson(u));
      }
      const factor = path.match(/^\/auth\/v1\/factors(?:\/([0-9a-f-]+))?(?:\/(challenge|verify))?$/);
      if (factor) {
        const u = claims.role === 'authenticated' ? users.get(claims.sub) : null;
        if (!u) return send(res, 403, { code: 403, error_code: 'bad_jwt', msg: 'invalid claim: missing sub claim' });
        u.factors ??= [];
        if (!factor[1] && req.method === 'POST') {
          const f = { id: randomUUID(), status: 'unverified', secret: base32(randomBytes(20)) };
          u.factors.push(f);
          await db.q('insert into auth.mfa_factors (id, user_id) values ($1, $2)', [f.id, u.id]);
          return send(res, 200, { id: f.id, type: 'totp', friendly_name: 'Authenticator app', totp: { qr_code: '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 120 60"><text x="60" y="34" font-size="10" text-anchor="middle">Local test: use the key</text></svg>', secret: f.secret, uri: `otpauth://totp/Luxurycon:${u.email}?secret=${f.secret}&issuer=Luxurycon` } });
        }
        const f = u.factors.find((x) => x.id === factor[1]);
        if (!f) return send(res, 404, { code: 404, error_code: 'mfa_factor_not_found', msg: 'Factor not found' });
        if (factor[2] === 'challenge') return send(res, 200, { id: randomUUID(), type: 'totp', expires_at: Math.floor(Date.now() / 1000) + 300 });
        if (factor[2] === 'verify') {
          if (![-1, 0, 1].some((d) => totp(f.secret, d) === String(json().code))) return send(res, 422, { code: 422, error_code: 'mfa_verification_failed', msg: 'Invalid TOTP code entered' });
          f.status = 'verified';
          await db.q(`update auth.mfa_factors set status = 'verified' where id = $1`, [f.id]);
          return send(res, 200, session(u, 'aal2'));
        }
        if (req.method === 'DELETE') {
          if (f.status === 'verified' && claims.aal !== 'aal2') return send(res, 422, { code: 422, error_code: 'insufficient_aal', msg: 'AAL2 required to unenroll verified factor' });
          u.factors = u.factors.filter((x) => x !== f);
          await db.q('delete from auth.mfa_factors where id = $1', [f.id]);
          return send(res, 200, { id: f.id });
        }
      }
      const adminUser = path.match(/^\/auth\/v1\/admin\/users\/([0-9a-f-]+)$/);
      if (adminUser && req.method === 'PUT') {
        const u = users.get(adminUser[1]), body = json();
        if (claims.role !== 'service_role' || !u) return send(res, 403, { code: 403, error_code: 'not_admin', msg: 'User not allowed' });
        if (body.email && byEmail(body.email) && byEmail(body.email) !== u) return send(res, 422, { code: 422, error_code: 'email_exists', msg: 'A user with this email address has already been registered' });
        if (body.email) { u.email = String(body.email).toLowerCase(); await db.q('update auth.users set email = $2 where id = $1', [u.id, u.email]); }
        return send(res, 200, userJson(u));
      }
      const adminFactor = path.match(/^\/auth\/v1\/admin\/users\/([0-9a-f-]+)\/factors(?:\/([0-9a-f-]+))?$/);
      if (adminFactor) {
        const u = users.get(adminFactor[1]);
        if (claims.role !== 'service_role' || !u) return send(res, 403, { code: 403, error_code: 'not_admin', msg: 'User not allowed' });
        if (req.method === 'GET') return send(res, 200, userJson(u).factors);
        u.factors = (u.factors ?? []).filter((x) => x.id !== adminFactor[2]);
        await db.q('delete from auth.mfa_factors where id = $1', [adminFactor[2]]);
        return send(res, 200, { id: adminFactor[2] });
      }
      if (path === '/auth/v1/logout' && req.method === 'POST') return send(res, 204);
      if (path === '/auth/v1/verify' && req.method === 'POST') {
        const body = json();
        const link = links.get(body.token_hash);
        if (!link || !users.has(link.userId)) return send(res, 403, { code: 403, error_code: 'otp_expired', msg: 'Email link is invalid or has expired' });
        links.delete(body.token_hash);
        return send(res, 200, session(users.get(link.userId)));
      }
      if (path === '/auth/v1/recover' && req.method === 'POST') return send(res, 200, {}); // no mail is sent locally
      if (path === '/auth/v1/admin/generate_link' && req.method === 'POST') {
        if (claims.role !== 'service_role') return send(res, 403, { code: 403, error_code: 'not_admin', msg: 'User not allowed' });
        const body = json();
        let u = byEmail(body.email);
        if (body.type === 'invite') {
          if (u) return send(res, 422, { code: 422, error_code: 'email_exists', msg: 'A user with this email address has already been registered' });
          u = { id: randomUUID(), email: String(body.email).toLowerCase(), password: null, created_at: new Date().toISOString() };
          users.set(u.id, u);
          await db.q('insert into auth.users (id, email) values ($1, $2)', [u.id, u.email]);
        } else if (!u) return send(res, 404, { code: 404, error_code: 'user_not_found', msg: 'User with this email not found' });
        const hashed = randomBytes(28).toString('hex');
        links.set(hashed, { userId: u.id, type: body.type });
        return send(res, 200, { ...userJson(u), action_link: `http://localhost:${port}/auth/v1/verify?token=${hashed}&type=${body.type}`, email_otp: '000000', hashed_token: hashed, redirect_to: '', verification_type: body.type });
      }

      // ---- PostgREST --------------------------------------------------------------------------
      if (path.startsWith('/rest/v1/rpc/') && req.method === 'POST') return await restRpc(res, claims, path.slice('/rest/v1/rpc/'.length), json());
      if (path.startsWith('/rest/v1/') && ['GET', 'HEAD'].includes(req.method)) return await restSelect(req, res, claims, path.slice('/rest/v1/'.length), url.searchParams);
      if (path.startsWith('/rest/v1/')) return send(res, 405, { code: 'PGRST105', message: 'Tables are read-only. Changes go through rpc/command.' });

      // ---- Storage ----------------------------------------------------------------------------
      if (path.startsWith('/storage/v1/object/sign/') && req.method === 'POST') {
        const key = path.slice('/storage/v1/object/sign/'.length);
        const [bucket, ...rest] = key.split('/');
        const found = await asCaller(claims, (tx) => tx.query('select 1 from storage.objects where bucket_id = $1 and name = $2', [bucket, rest.join('/')]));
        if (!found.rows.length || !blobs.has(key)) return send(res, 400, { statusCode: '404', error: 'not_found', message: 'Object not found' });
        const token = randomBytes(24).toString('base64url');
        signedUrls.set(token, key);
        return send(res, 200, { signedURL: `/object/sign/${key.split('/').map(encodeURIComponent).join('/')}?token=${token}` });
      }
      if (path.startsWith('/storage/v1/object/') && req.method === 'POST') {
        const key = path.slice('/storage/v1/object/'.length);
        const [bucket, ...rest] = key.split('/');
        // the insert policy on storage.objects decides, as it does in Supabase Storage
        await asCaller(claims, (tx) => tx.query('insert into storage.objects (bucket_id, name) values ($1, $2)', [bucket, rest.join('/')]));
        let body = raw; let type = req.headers['content-type'] ?? 'application/octet-stream';
        const boundary = /boundary=(.+)$/.exec(type)?.[1];
        if (boundary) { // multipart upload from the browser: keep the file part
          const text = raw.toString('latin1');
          for (const part of text.split(`--${boundary}`)) {
            if (!/filename=/.test(part)) continue;
            const head = part.indexOf('\r\n\r\n');
            type = /content-type:\s*([^\r\n]+)/i.exec(part.slice(0, head))?.[1] ?? 'application/octet-stream';
            body = Buffer.from(part.slice(head + 4, part.endsWith('\r\n') ? -2 : undefined), 'latin1');
          }
        }
        blobs.set(key, { body, type });
        return send(res, 200, { Key: key, Id: randomUUID() });
      }
      // the real copy is made by the data service (data/backup.mjs)
      if (path === '/backup' && req.method === 'POST') return claims.role === 'service_role' ? send(res, 200, Buffer.from('Local test: not a real backup.'), { 'Content-Type': 'application/x-tar' }) : send(res, 403, { message: 'Not allowed.' });
      return send(res, 404, { message: `Not served by the local stack: ${req.method} ${path}` });
    } catch (e) {
      if (path.startsWith('/storage/')) return send(res, 400, { statusCode: e.code === '42501' ? '403' : '400', error: 'Unauthorized', message: e.message });
      return dbError(res, e);
    }
  });
  server.on('upgrade', (_req, socket) => socket.destroy()); // realtime is not served: the inbox refreshes on navigation
  server.keepAliveTimeout = 120000; // longer than the web part keeps a connection, so none is closed while it is used again
  await new Promise((resolve) => server.listen(port, '127.0.0.1', resolve));
  return { url: `http://127.0.0.1:${port}`, anonKey, serviceKey, db, close: async () => { server.close(); await db.close(); } };
}
