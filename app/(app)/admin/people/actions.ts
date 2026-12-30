'use server';

import { getMe } from '@/lib/session';
import { createClient } from '@/lib/supabase/server';
import { appUrl } from '@/lib/supabase/env';
import { createAdminClient } from '@/lib/supabase/admin';

type AdminPerson = { id: string; name: string; email: string | null; status: string; has_login: boolean };
export type LoginLinkResult = { ok: true; link: string; email: string; name: string } | { ok: false; message: string };

/**
 * Issues a one-time sign-in link for an employee (first login or password reset) and links the
 * login to the person record. Management or the platform operator only. The link is shown to
 * the caller to hand over in person or by a channel they trust: no email service is required.
 */
export async function issueLoginLink(personId: string): Promise<LoginLinkResult> {
  const me = await getMe();
  if (!(me.is_mgt || me.is_it)) return { ok: false, message: 'Only management or the platform operator can issue a login.' };
  if (personId === me.person.id) return { ok: false, message: 'Use “Forgot password” on the sign-in page for your own account.' };

  const supabase = await createClient();
  const { data, error } = await supabase.rpc('admin_people');
  if (error) return { ok: false, message: error.message };
  const person = ((data ?? []) as AdminPerson[]).find((p) => p.id === personId);
  if (!person) return { ok: false, message: 'This employee record is unavailable.' };
  if (person.status !== 'active') return { ok: false, message: 'Activate the employee record first.' };
  if (!person.email) return { ok: false, message: 'Add the employee’s email address first. It is their sign-in name.' };

  let admin;
  try { admin = createAdminClient(); } catch (e) { return { ok: false, message: e instanceof Error ? e.message : 'The server is not configured to issue logins.' }; }

  // the database checks who may do this, records it and tells the managers, before any link exists
  const noted = await admin.rpc('admin_note_login_action', { p_person: person.id, p_actor: me.person.id, p_kind: 'link' });
  if (noted.error) return { ok: false, message: noted.error.message };

  // "invite" creates the login when it does not exist yet. "recovery" serves an existing one.
  let link = await admin.auth.admin.generateLink({ type: person.has_login ? 'recovery' : 'invite', email: person.email });
  if (link.error && !person.has_login) link = await admin.auth.admin.generateLink({ type: 'recovery', email: person.email });
  if (link.error || !link.data?.user || !link.data.properties?.hashed_token) {
    return { ok: false, message: `The login could not be prepared: ${link.error?.message ?? 'no link was returned'}.` };
  }
  const linked = await admin.rpc('admin_link_person', { p_person: person.id, p_auth_user: link.data.user.id, p_actor: me.person.id });
  if (linked.error) return { ok: false, message: linked.error.message };

  const type = link.data.properties.verification_type === 'recovery' ? 'recovery' : 'invite';
  return { ok: true, name: person.name, email: person.email, link: `${appUrl()}/auth/confirm?token_hash=${encodeURIComponent(link.data.properties.hashed_token)}&type=${type}` };
}

/**
 * For a lost phone: removes the authenticator from a colleague's login so the password alone
 * signs in until they set it up again. Recorded, and announced to every manager.
 */
export async function removeTwoStepFor(personId: string): Promise<{ ok: boolean; message: string }> {
  const me = await getMe();
  if (!(me.is_mgt || me.is_it)) return { ok: false, message: 'Only management or the platform operator can do this.' };
  if (personId === me.person.id) return { ok: false, message: 'Use “My account” for your own login.' };
  let admin;
  try { admin = createAdminClient(); } catch (e) { return { ok: false, message: e instanceof Error ? e.message : 'The server is not configured for this.' }; }
  const { data: person } = await admin.from('people').select('auth_user_id').eq('id', personId).maybeSingle();
  if (!person?.auth_user_id) return { ok: false, message: 'This employee has no login.' };
  const { data, error } = await admin.auth.admin.mfa.listFactors({ userId: person.auth_user_id });
  if (error) return { ok: false, message: error.message };
  if (!data.factors.length) return { ok: false, message: 'Two-step sign-in is not set up on this login.' };
  // record and announce first: a removal must never happen without its trace
  const noted = await admin.rpc('admin_note_login_action', { p_person: personId, p_actor: me.person.id, p_kind: 'two_step_removed' });
  if (noted.error) return { ok: false, message: noted.error.message };
  for (const f of data.factors) {
    const gone = await admin.auth.admin.mfa.deleteFactor({ id: f.id, userId: person.auth_user_id });
    if (gone.error) return { ok: false, message: gone.error.message };
  }
  return { ok: true, message: 'Two-step sign-in was removed. They should set it up again at the next sign-in.' };
}
