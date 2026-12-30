// First-time setup: gives one seeded manager a login.
//
//   node --env-file=.env.local scripts/bootstrap.mjs <employee-ref> <email>
//   e.g. LC-E-0001 for Burook Mesfin, LC-E-0002 for Samuel Fissiha
//
// It creates (or finds) the Supabase login for that email, links it to the employee record and
// prints a one-time link. Opening the link signs the person in once and asks for a password.
// Nothing is emailed. After the two managers can sign in, every other login is issued from
// Administration > People inside the app, and this script is not needed again.
import { createClient } from '@supabase/supabase-js';

const [ref, email] = process.argv.slice(2);
const url = process.env.SUPABASE_URL ?? process.env.NEXT_PUBLIC_SUPABASE_URL;
const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
const appUrl = (process.env.NEXT_PUBLIC_APP_URL ?? '').replace(/\/$/, '');

function fail(message) { console.error(message); process.exit(1); }

if (!ref || !email || !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) fail('Usage: node --env-file=.env.local scripts/bootstrap.mjs <employee-ref> <email>');
if (!url || !key || !appUrl) fail('Set NEXT_PUBLIC_SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY and NEXT_PUBLIC_APP_URL (see .env.example).');

const supabase = createClient(url, key, { auth: { autoRefreshToken: false, persistSession: false } });

const { data: person, error: personError } = await supabase
  .from('people').select('id, full_name, status, auth_user_id, is_service_account').eq('employee_ref', ref).maybeSingle();
if (personError) fail(`Could not read the employee record: ${personError.message}. Have the migrations been applied?`);
if (!person || person.is_service_account) fail(`No employee record with reference ${ref}.`);
if (person.status !== 'active') fail(`${person.full_name} is not active. Activate the record first.`);

let link = await supabase.auth.admin.generateLink({ type: 'invite', email });
if (link.error) link = await supabase.auth.admin.generateLink({ type: 'recovery', email }); // the login already exists
if (link.error || !link.data?.user || !link.data.properties?.hashed_token) fail(`Could not prepare the login: ${link.error?.message ?? 'no link returned'}`);

const linked = await supabase.rpc('admin_link_person', { p_person: person.id, p_auth_user: link.data.user.id });
if (linked.error) fail(`Could not link the login: ${linked.error.message}`);

const type = link.data.properties.verification_type === 'recovery' ? 'recovery' : 'invite';
console.log(`Login ready for ${person.full_name} (${ref}).`);
console.log('One-time link (open it on the device that will be used, then choose a password):');
console.log(`${appUrl}/auth/confirm?token_hash=${encodeURIComponent(link.data.properties.hashed_token)}&type=${type}`);
