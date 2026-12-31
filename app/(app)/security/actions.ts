'use server';

import { revalidatePath } from 'next/cache';
import { randomUUID } from 'node:crypto';
import { createClient as createPlainClient } from '@supabase/supabase-js';
import { createClient } from '@/lib/supabase/server';
import { supabaseKey, supabaseUrl } from '@/lib/supabase/env';

export type EnrolStart = { ok: true; factorId: string; qr: string; secret: string } | { ok: false; message: string };
export type StepState = { error?: string; done?: boolean } | null;

/** Starts setup. An unfinished earlier attempt is discarded, a finished one is never replaced here. */
export async function startTwoStep(): Promise<EnrolStart> {
  const supabase = await createClient();
  const { data: factors, error: listError } = await supabase.auth.mfa.listFactors();
  if (listError) return { ok: false, message: 'Your account could not be read. Try again.' };
  if (factors.totp.length) return { ok: false, message: 'Two-step sign-in is already on.' };
  for (const f of factors.all) if (f.status === 'unverified') await supabase.auth.mfa.unenroll({ factorId: f.id });
  const { data, error } = await supabase.auth.mfa.enroll({ factorType: 'totp', issuer: 'Luxurycon', friendlyName: 'Authenticator app' });
  if (error) return { ok: false, message: `Setup could not start: ${error.message}` };
  return { ok: true, factorId: data.id, qr: data.totp.qr_code, secret: data.totp.secret };
}

export async function confirmTwoStep(_prev: StepState, form: FormData): Promise<StepState> {
  const code = String(form.get('code') ?? '').replace(/\s/g, '');
  const factorId = String(form.get('factor') ?? '');
  if (!/^\d{6}$/.test(code)) return { error: 'Enter the 6 digits shown in the app.' };
  const supabase = await createClient();
  const { error } = await supabase.auth.mfa.challengeAndVerify({ factorId, code });
  if (error) return { error: 'That code is not correct. Wait for the next one and try again.' };
  revalidatePath('/', 'layout');
  return { done: true };
}

export async function changePassword(_prev: StepState, form: FormData): Promise<StepState> {
  const current = String(form.get('current') ?? ''), password = String(form.get('password') ?? '');
  if (!current) return { error: 'Enter your present password.' };
  if (password.length < 10) return { error: 'Use at least 10 characters.' };
  if (password !== String(form.get('again') ?? '')) return { error: 'The two entries of the new password do not match.' };
  if (password === current) return { error: 'The new password is the same as the present one.' };
  const supabase = await createClient();
  const { data } = await supabase.auth.getUser();
  if (!data.user?.email) return { error: 'Your session has ended. Sign in again.' };
  // checked beside this session: signing in on it would drop the second step it already passed
  const beside = createPlainClient(supabaseUrl(), supabaseKey(), { auth: { autoRefreshToken: false, persistSession: false } });
  const known = await beside.auth.signInWithPassword({ email: data.user.email, password: current });
  if (known.error) return { error: known.error.status === 429 ? 'Too many attempts. Wait a few minutes and try again.' : 'The present password is not correct.' };
  const { error } = await supabase.auth.updateUser({ password });
  if (error) { await beside.auth.signOut({ scope: 'local' }); return { error: error.message }; }
  await supabase.auth.signOut({ scope: 'others' });
  const noted = await supabase.rpc('command', { p_command_id: randomUUID(), p_operation: 'person.password_changed', p_payload: {} });
  if (noted.error || !(noted.data as { ok?: boolean } | null)?.ok) console.error('password change was not recorded', noted.error?.message ?? noted.data);
  return { done: true };
}

/** Moving to a new phone. Supabase only allows this in a session that already used the code. */
export async function removeTwoStep(): Promise<StepState> {
  const supabase = await createClient();
  const { data } = await supabase.auth.mfa.listFactors();
  for (const f of data?.totp ?? []) {
    const { error } = await supabase.auth.mfa.unenroll({ factorId: f.id });
    if (error) return { error: 'It could not be removed. Sign in again with your code first.' };
  }
  await supabase.auth.refreshSession();
  revalidatePath('/', 'layout');
  return { done: true };
}
