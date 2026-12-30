// Starts the local stand-in and the Next.js dev server wired to it.  npm run dev:local [-- --bare] [-- --prod]
import { spawn } from 'node:child_process';
import { writeFileSync } from 'node:fs';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { startStack } from './server.mjs';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..');
const bare = process.argv.includes('--bare');
const appPort = Number(process.env.PORT ?? 3000);
const stack = await startStack({ port: Number(process.env.LOCAL_STACK_PORT ?? 54321), bare });
const env = {
  NEXT_PUBLIC_SUPABASE_URL: stack.url, NEXT_PUBLIC_SUPABASE_ANON_KEY: stack.anonKey, NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY: '',
  SUPABASE_SERVICE_ROLE_KEY: stack.serviceKey, NEXT_PUBLIC_APP_URL: `http://localhost:${appPort}`,
};
// for scripts/bootstrap.mjs and the worker in another terminal: node --env-file=tests/local-stack/.env.stack ...
writeFileSync(resolve(root, 'tests', 'local-stack', '.env.stack'), Object.entries(env).map(([k, v]) => `${k}=${v}`).join('\n') + '\n');
console.log(`Local stand-in for Supabase on ${stack.url} (${bare ? 'bare: only seeded reference data' : 'seeded with test logins, see tests/local-stack/seed.mjs'}). Data is in memory.`);

// --prod builds first and serves the production build, as the deployed service would
const prod = process.argv.includes('--prod');
const bin = resolve(root, 'node_modules', 'next', 'dist', 'bin', 'next');
const opts = { cwd: root, stdio: 'inherit', env: { ...process.env, ...env, ...(prod ? { LOCAL_DIST_DIR: process.env.LOCAL_DIST_DIR || '.next-local' } : {}) } };
if (prod) {
  const code = await new Promise((done) => spawn(process.execPath, [bin, 'build'], opts).on('exit', done));
  if (code !== 0) { await stack.close().catch(() => {}); process.exit(code ?? 1); }
}
const next = spawn(process.execPath, [bin, prod ? 'start' : 'dev', '-p', String(appPort)], opts);
// the background worker's round, so that reminders and daily reports keep running in the local copy
if (!bare) setInterval(() => {
  fetch(`${stack.url}/rest/v1/rpc/worker_tick`, { method: 'POST', headers: { Authorization: `Bearer ${stack.serviceKey}`, apikey: stack.serviceKey, 'Content-Type': 'application/json' }, body: '{}' })
    .then(async (r) => { if (!r.ok) console.error(`local worker: ${await r.text()}`); }, (e) => console.error(`local worker: ${e.message}`));
}, 60_000).unref();
const stop = async () => { next.kill(); await stack.close().catch(() => {}); process.exit(0); };
process.on('SIGINT', stop); process.on('SIGTERM', stop);
next.on('exit', async (code) => { await stack.close().catch(() => {}); process.exit(code ?? 0); });
