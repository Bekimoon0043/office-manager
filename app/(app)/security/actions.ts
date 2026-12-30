'use server';

import { revalidatePath } from 'next/cache';
import { createClient } from '@/lib/supabase/server';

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
