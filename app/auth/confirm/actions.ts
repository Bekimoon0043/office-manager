'use server';

import { redirect } from 'next/navigation';
import type { EmailOtpType } from '@supabase/supabase-js';
import { createClient } from '@/lib/supabase/server';

const TYPES: EmailOtpType[] = ['invite', 'recovery', 'magiclink', 'email', 'signup'];

export async function acceptLink(form: FormData) {
  const token_hash = String(form.get('token_hash') ?? ''), type = TYPES.find((t) => t === form.get('type'));
  if (!token_hash || !type) redirect('/login?error=link');
  const { error } = await (await createClient()).auth.verifyOtp({ type, token_hash });
  redirect(error ? '/login?error=link' : '/set-password');
}
