import 'server-only';

import { randomUUID } from 'node:crypto';
import type { SupabaseClient } from '@supabase/supabase-js';
import { createAdminClient } from '@/lib/supabase/admin';
import { appUrl } from '@/lib/supabase/env';

/** Login administration, shared by the website and the phone app. `client` always acts as the signed-in person. */
export type LoginActor = { client: SupabaseClient; personId: string; mayAdminister: boolean };
export type LoginLinkResult = { ok: true; link: string; email: string; name: string } | { ok: false; message: string };
export type LoginResult = { ok: boolean; message: string };

type AdminPerson = { id: string; name: string; email: string | null; status: string; has_login: boolean };

const adminClient = (): { admin: SupabaseClient } | { message: string } => {
  try { return { admin: createAdminClient() }; } catch (e) { return { message: e instanceof Error ? e.message : 'The server is not configured for this.' }; }
};

/**
 * Issues a one-time sign-in link for an employee (first login or password reset) and links the
 * login to the person record. The link is shown to the caller to hand over in person or by a
 * channel they trust: no email service is required.
 */
export async function issueLink({ client, personId: actor, mayAdminister }: LoginActor, personId: string): Promise<LoginLinkResult> {
  if (!mayAdminister) return { ok: false, message: 'Only management or the platform operator can issue a login.' };
  if (personId === actor) return { ok: false, message: 'Change your own password under “My account”.' };
  const { data, error } = await client.rpc('admin_people');
  if (error) return { ok: false, message: error.message };
  const person = ((data ?? []) as AdminPerson[]).find((p) => p.id === personId);
  if (!person) return { ok: false, message: 'This employee record is unavailable.' };
  if (person.status !== 'active') return { ok: false, message: 'Activate the employee record first.' };
  if (!person.email) return { ok: false, message: 'Add the employee’s email address first. It is their sign-in name.' };

  const got = adminClient();
  if ('message' in got) return { ok: false, message: got.message };
  const { admin } = got;
  // the database checks who may do this, records it and tells the managers, before any link exists
  const noted = await admin.rpc('admin_note_login_action', { p_person: person.id, p_actor: actor, p_kind: 'link' });
  if (noted.error) return { ok: false, message: noted.error.message };

  // "invite" creates the login when it does not exist yet. "recovery" serves an existing one.
  let link = await admin.auth.admin.generateLink({ type: person.has_login ? 'recovery' : 'invite', email: person.email });
  if (link.error && !person.has_login) link = await admin.auth.admin.generateLink({ type: 'recovery', email: person.email });
  if (link.error || !link.data?.user || !link.data.properties?.hashed_token) {
    return { ok: false, message: `The login could not be prepared: ${link.error?.message ?? 'no link was returned'}.` };
  }
  const linked = await admin.rpc('admin_link_person', { p_person: person.id, p_auth_user: link.data.user.id, p_actor: actor });
  if (linked.error) return { ok: false, message: linked.error.message };

  const type = link.data.properties.verification_type === 'recovery' ? 'recovery' : 'invite';
  return { ok: true, name: person.name, email: person.email, link: `${appUrl()}/auth/confirm?token_hash=${encodeURIComponent(link.data.properties.hashed_token)}&type=${type}` };
}

/**
 * For a lost phone: removes the authenticator from a colleague's login so the password alone
 * signs in until they set it up again. Recorded, and announced to every manager.
 */
export async function removeAuthenticator({ personId: actor, mayAdminister }: LoginActor, personId: string): Promise<LoginResult> {
  if (!mayAdminister) return { ok: false, message: 'Only management or the platform operator can do this.' };
  if (personId === actor) return { ok: false, message: 'Use “My account” for your own login.' };
  const got = adminClient();
  if ('message' in got) return { ok: false, message: got.message };
  const { admin } = got;
  const { data: person } = await admin.from('people').select('auth_user_id').eq('id', personId).maybeSingle();
  if (!person?.auth_user_id) return { ok: false, message: 'This employee has no login.' };
  const { data, error } = await admin.auth.admin.mfa.listFactors({ userId: person.auth_user_id });
  if (error) return { ok: false, message: error.message };
  if (!data.factors.length) return { ok: false, message: 'Two-step sign-in is not set up on this login.' };
  // record and announce first: a removal must never happen without its trace
  const noted = await admin.rpc('admin_note_login_action', { p_person: personId, p_actor: actor, p_kind: 'two_step_removed' });
  if (noted.error) return { ok: false, message: noted.error.message };
  for (const f of data.factors) {
    const gone = await admin.auth.admin.mfa.deleteFactor({ id: f.id, userId: person.auth_user_id });
    if (gone.error) return { ok: false, message: gone.error.message };
  }
  return { ok: true, message: 'Two-step sign-in was removed. They should set it up again at the next sign-in.' };
}

/** The record changes first, because the database decides who may do this. The login follows, or the record goes back. */
export async function changeSignInEmail({ client, mayAdminister }: LoginActor, personId: string, email: string): Promise<LoginResult> {
  if (!mayAdminister) return { ok: false, message: 'Only management or the platform operator can do this.' };
  const got = adminClient();
  if ('message' in got) return { ok: false, message: got.message };
  const { admin } = got;
  const save = (to: string) => client.rpc('command', { p_command_id: randomUUID(), p_operation: 'person.change_email', p_payload: { person_id: personId, email: to } });
  const { data, error } = await save(email);
  const result = data as { ok: boolean; message?: string; before?: string | null } | null;
  if (error || !result) return { ok: false, message: 'The email could not be changed. Check your connection and try again.' };
  if (!result.ok) return { ok: false, message: result.message ?? 'The email could not be changed.' };
  const { data: person, error: missing } = await admin.from('people').select('auth_user_id, email').eq('id', personId).maybeSingle();
  if (missing || !person) return { ok: false, message: 'The record was changed, but the login could not be read. Save the same email again.' };
  if (!person.auth_user_id) return { ok: true, message: 'The email was saved. Create the login when they are ready to start.' };
  const changed = await admin.auth.admin.updateUserById(person.auth_user_id, { email: person.email, email_confirm: true });
  if (changed.error) {
    const back = result.before && result.before !== person.email ? await save(result.before) : null;
    const undone = Boolean((back?.data as { ok?: boolean } | null)?.ok);
    return { ok: false, message: `The login refused this email: ${changed.error.message}. ${undone ? 'Nothing was changed.' : 'The record already shows it. Save the correct email again.'}` };
  }
  return { ok: true, message: `They now sign in as ${person.email}. The password stays the same.` };
}
