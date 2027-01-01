// Puts a downloaded backup back. It replaces everything in the data service named in .env.local.
//   npm run restore -- <backup.tar> REPLACE
import { createReadStream, existsSync } from 'node:fs';
import { Readable } from 'node:stream';

const [file, sure] = process.argv.slice(2), url = process.env.NEXT_PUBLIC_SUPABASE_URL, key = process.env.SUPABASE_SERVICE_ROLE_KEY;
if (!file || !existsSync(file) || sure !== 'REPLACE' || !url || !key) { console.error('Usage: npm run restore -- <backup.tar> REPLACE   (the address and the server key are read from .env.local)'); process.exit(1); }
console.log(`Sending the backup to ${url} ...`);
const r = await fetch(`${url}/restore`, { method: 'PUT', headers: { authorization: `Bearer ${key}` }, body: Readable.toWeb(createReadStream(file)), duplex: 'half' });
const answer = await r.json().catch(() => ({}));
if (!r.ok) { console.error(answer.message ?? `The data service answered ${r.status}.`); process.exit(1); }
console.log(`The backup of ${answer.made_at} is restored. Now remove ALLOW_RESTORE from the data service.`);