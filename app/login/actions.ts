'use server';

import { redirect } from 'next/navigation';
import { safePath } from '@/lib/safe-path';
import { createClient } from '@/lib/supabase/server';
import { appUrl } from '@/lib/supabase/env';

export type LoginState = { error?: string; notice?: string } | null;

export async function signIn(_prev: LoginState, form: FormData): Promise<LoginState> {
  const email = String(form.get('email') ?? '').trim();
  const password = String(form.get('password') ?? '');
  if (!email || !password) return { error: 'Enter your email address and password.' };
  const supabase = await createClient();
  const { error } = await supabase.auth.signInWithPassword({ email, password });
  if (error) return { error: 'The email address or password is not correct.' };
  const next = safePath(form.get('next'));
  const { data: level } = await supabase.auth.mfa.getAuthenticatorAssuranceLevel();
  if (level?.nextLevel === 'aal2' && level.currentLevel !== 'aal2') redirect(next === '/' ? '/login/verify' : `/login/verify?next=${encodeURIComponent(next)}`);
  redirect(next);
}

export async function verifyCode(_prev: LoginState, form: FormData): Promise<LoginState> {
  const code = String(form.get('code') ?? '').replace(/\s/g, '');
  if (!/^\d{6}$/.test(code)) return { error: 'Enter the 6 digits shown in the app.' };
  const supabase = await createClient();
  const { data } = await supabase.auth.mfa.listFactors();
  const factor = data?.totp[0];
  if (!factor) return { error: 'Your session has ended. Sign out and sign in again.' };
  const { error } = await supabase.auth.mfa.challengeAndVerify({ factorId: factor.id, code });
  if (error) return { error: 'That code is not correct. Wait for the next one and try again.' };
  redirect(safePath(form.get('next')));
}

export async function requestReset(_prev: LoginState, form: FormData): Promise<LoginState> {
  const email = String(form.get('email') ?? '').trim();
  if (!email) return { error: 'Enter your email address.' };
  const supabase = await createClient();
  await supabase.auth.resetPasswordForEmail(email, { redirectTo: `${appUrl()}/auth/callback?next=/set-password` });
  // the same answer whether or not the address is registered
  return { notice: 'If this address has a Luxurycon login, a reset link has been sent to it.' };
}

export async function signOut() {
  const supabase = await createClient();
  await supabase.auth.signOut();
  redirect('/login');
}

export async function setPassword(_prev: LoginState, form: FormData): Promise<LoginState> {
  const password = String(form.get('password') ?? '');
  const again = String(form.get('again') ?? '');
  if (password.length < 10) return { error: 'Use at least 10 characters.' };
  if (password !== again) return { error: 'The two entries do not match.' };
  const supabase = await createClient();
  const { data } = await supabase.auth.getUser();
  if (!data.user) return { error: 'The link has expired. Ask management for a new one.' };
  const { error } = await supabase.auth.updateUser({ password });
  if (error) return { error: error.message };
  // whoever knew the old password is signed out everywhere else
  await supabase.auth.signOut({ scope: 'others' });
  redirect('/');
}
