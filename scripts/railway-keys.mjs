// Writes the variables of the three Railway services to .env.railway, with new random keys.
//   npm run railway:keys -- https://<address of the website>
import { randomBytes } from 'node:crypto';
import { existsSync, writeFileSync } from 'node:fs';
import { platformKeys } from '../data/keys.mjs';

const app = (process.argv[2] ?? '').replace(/\/$/, '');
if (!/^https:\/\/[^/]+$/.test(app)) { console.error('Usage: npm run railway:keys -- https://<address of the website>'); process.exit(1); }
if (existsSync('.env.railway')) { console.error('.env.railway already exists. New keys would end every session and lock the services out. Delete the file first if you want that.'); process.exit(1); }
const secret = randomBytes(48).toString('base64url'), { anon, service } = platformKeys(secret), url = 'https://${{data.RAILWAY_PUBLIC_DOMAIN}}';
writeFileSync('.env.railway', `# Secret. Paste each block into Railway: the service, Variables, Raw Editor. Never send or commit this file.

# ===== service "data" =====
DATABASE_URL=\${{Postgres.DATABASE_URL}}
JWT_SECRET=${secret}
APP_URL=${app}

# ===== service of the website =====
NEXT_PUBLIC_SUPABASE_URL=${url}
NEXT_PUBLIC_SUPABASE_ANON_KEY=${anon}
NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY=${anon}
SUPABASE_SERVICE_ROLE_KEY=${service}
NEXT_PUBLIC_APP_URL=${app}

# ===== service "worker" =====
NEXT_PUBLIC_SUPABASE_URL=${url}
SUPABASE_SERVICE_ROLE_KEY=${service}
`, { mode: 0o600 });
console.log('Written to .env.railway. Follow docs/railway.md.');