// The backup: one .tar file with the whole database, every uploaded file, and a list with a checksum of each.
// The list is written last, so a download that broke off is recognised and never restored.
import { spawn } from 'node:child_process';
import { createHash, randomUUID } from 'node:crypto';
import { createReadStream, createWriteStream } from 'node:fs';
import { mkdir, open, rename, rm, stat } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { Readable } from 'node:stream';
import { pipeline } from 'node:stream/promises';

const README = `Luxurycon platform backup

database.dump   the whole database, with the logins
files/          every uploaded document and photo, which can be opened from here
manifest.json   the list of all of it, with checksums

Keep this file private: it holds all company records. How to restore it: docs/railway.md, "Restore a backup".
`;

export const run = (command, args, env = {}) => new Promise((done, fail) => {
  const child = spawn(command, args, { env: { PATH: process.env.PATH, ...env }, stdio: ['ignore', 'ignore', 'pipe'] });
  let said = '';
  child.stderr.on('data', (d) => { said = (said + d).slice(-4000); });
  child.on('error', fail);
  child.on('exit', (code) => (code === 0 ? done() : fail(new Error(`${command} ended with ${code}: ${said.trim()}`))));
});

/** Connection settings as environment, so that the password is never on a command line. */
export function pgEnv(url) {
  const u = new URL(url);
  return {
    PGHOST: u.hostname, PGPORT: u.port || '5432', PGUSER: decodeURIComponent(u.username), PGPASSWORD: decodeURIComponent(u.password), PGDATABASE: u.pathname.slice(1),
    ...(u.searchParams.get('sslmode') ? { PGSSLMODE: u.searchParams.get('sslmode') } : {}),
  };
}

function header(name, size) {
  const h = Buffer.alloc(512);
  const put = (text, at, length) => h.write(text, at, length, 'latin1');
  put(name, 0, 100); put('0000600\0', 100, 8); put('0000000\0', 108, 8); put('0000000\0', 116, 8);
  put(`${size.toString(8).padStart(11, '0')}\0`, 124, 12); put(`${Math.floor(Date.now() / 1000).toString(8).padStart(11, '0')}\0`, 136, 12);
  put('        ', 148, 8); put('0', 156, 1); put('ustar\0' + '00', 257, 8);
  put(`${h.reduce((a, b) => a + b, 0).toString(8).padStart(6, '0')}\0 `, 148, 8);
  return h;
}
const padding = (size) => Buffer.alloc((512 - (size % 512)) % 512);
const plainName = (v) => {
  const clean = String(v ?? 'file').normalize('NFKD').replace(/[^A-Za-z0-9._-]+/g, '_').replace(/^[._]+/, '') || 'file';
  return clean.length <= 50 ? clean : clean.slice(0, 38) + clean.slice(-12);
};

/** A stream of the backup. The database copy is finished before the first byte, so a failure is a clear error. */
export async function createBackup({ pool, databaseUrl, filePath }) {
  const dump = join(tmpdir(), `backup-${randomUUID()}.dump`);
  try { await run('pg_dump', ['--format=custom', '--compress=6', `--file=${dump}`], pgEnv(databaseUrl)); } catch (e) { await rm(dump, { force: true }); throw e; }
  const { rows } = await pool.query(`select o.id, o.bucket_id, o.name, f.original_filename from storage.objects o left join public.document_files f on f.bucket = o.bucket_id and f.storage_path = o.name order by o.created_at, o.id`);

  async function* content() {
    const list = [];
    const text = function* (name, value) { const b = Buffer.from(value); yield header(name, b.length); yield b; yield padding(b.length); };
    const file = async function* (name, path, more = {}) {
      const { size } = await stat(path), hash = createHash('sha256');
      let sent = 0;
      yield header(name, size);
      for await (const chunk of createReadStream(path)) { hash.update(chunk); sent += chunk.length; yield chunk; }
      if (sent !== size) throw new Error(`${name} changed while it was copied.`);
      yield padding(size);
      list.push({ name, size, sha256: hash.digest('hex'), ...more });
    };
    try {
      yield* text('README.txt', README);
      yield* file('database.dump', dump);
      for (const r of rows) yield* file(`files/${r.id}/${plainName(r.original_filename ?? r.name.split('/').pop())}`, filePath(r.id), { id: r.id });
      yield* text('manifest.json', JSON.stringify({ made_at: new Date().toISOString(), entries: list }, null, 1));
      yield Buffer.alloc(1024);
    } finally { await rm(dump, { force: true }); }
  }
  return Readable.from(content(), { objectMode: false });
}

/** Reads a .tar written above. Returns where each entry begins. */
async function entries(path) {
  const handle = await open(path), out = new Map(), { size: total } = await handle.stat();
  try {
    for (let at = 0; at + 512 <= total;) {
      const h = Buffer.alloc(512);
      await handle.read(h, 0, 512, at);
      const name = h.toString('latin1', 0, 100).replace(/\0.*$/s, '');
      if (!name) break;
      const size = parseInt(h.toString('latin1', 124, 135), 8);
      if (!Number.isSafeInteger(size) || at + 512 + size > total) throw new Error('The backup file is damaged or incomplete.');
      out.set(name, { start: at + 512, size });
      at += 512 + size + padding(size).length;
    }
    return out;
  } finally { await handle.close(); }
}

/** Checks a backup completely before anything is replaced. */
export async function openBackup(path) {
  const all = await entries(path), part = (e) => (e.size ? createReadStream(path, { start: e.start, end: e.start + e.size - 1 }) : Readable.from([]));
  const last = all.get('manifest.json');
  if (!last || !all.has('database.dump')) throw new Error('The backup file is incomplete: its list is missing.');
  const chunks = [];
  for await (const c of part(last)) chunks.push(c);
  const manifest = JSON.parse(Buffer.concat(chunks));
  for (const e of manifest.entries) {
    const found = all.get(e.name), hash = createHash('sha256');
    if (!found || found.size !== e.size) throw new Error(`The backup file is damaged at ${e.name}.`);
    for await (const c of part(found)) hash.update(c);
    if (hash.digest('hex') !== e.sha256) throw new Error(`The backup file is damaged at ${e.name}.`);
    if (e.id && !/^[0-9a-f-]{36}$/.test(e.id)) throw new Error('The backup file has an unknown layout.');
  }
  return { manifest, extract: async (name, to) => { await mkdir(dirname(to), { recursive: true }); await pipeline(part(all.get(name)), createWriteStream(`${to}.part`)); await rename(`${to}.part`, to); } };
}

/**
 * Loads the backup into a new database beside the present one and swaps them only when it is complete.
 * The replaced database stays as "<name>_replaced" until the next restore. The caller has stopped everything else.
 */
export async function restoreBackup({ path, connect, databaseUrl, filePath }) {
  const backup = await openBackup(path);
  const dump = join(tmpdir(), `restore-${randomUUID()}.dump`), name = decodeURIComponent(new URL(databaseUrl).pathname.slice(1));
  const id = (v) => `"${v.replace(/"/g, '""')}"`, next = `${name}_restoring`, old = `${name}_replaced`;
  const on = (database) => { const u = new URL(databaseUrl); u.pathname = `/${encodeURIComponent(database)}`; return u.toString(); };
  try {
    for (const e of backup.manifest.entries) if (e.id) await backup.extract(e.name, filePath(e.id));
    await backup.extract('database.dump', dump);
    const here = await connect(databaseUrl);
    try { await here.query(`drop database if exists ${id(next)} with (force)`); await here.query(`create database ${id(next)} template template0`); } finally { await here.end(); }
    await run('pg_restore', ['--exit-on-error', `--dbname=${next}`, dump], pgEnv(on(next)));
    const beside = await connect(on('template1'));
    try {
      await beside.query(`drop database if exists ${id(old)} with (force)`);
      await beside.query('select pg_terminate_backend(pid) from pg_stat_activity where datname = $1', [name]);
      await beside.query(`alter database ${id(name)} rename to ${id(old)}`);
      try { await beside.query(`alter database ${id(next)} rename to ${id(name)}`); } catch (e) { await beside.query(`alter database ${id(old)} rename to ${id(name)}`); throw e; }
    } finally { await beside.end(); }
  } finally { await rm(dump, { force: true }); }
  return backup.manifest;
}
