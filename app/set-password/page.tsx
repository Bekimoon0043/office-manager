import type { Metadata } from 'next';
import { redirect } from 'next/navigation';
import { createClient } from '@/lib/supabase/server';
import { SetPasswordForm } from './set-password-form';
import { AuthFrame } from '@/components/auth-frame';

export const metadata: Metadata = { title: 'Choose a password' };

export default async function SetPasswordPage() {
  const supabase = await createClient();
  const { data } = await supabase.auth.getUser();
  if (!data.user) redirect('/login?error=link');
  return (
    <AuthFrame title="Choose a password" intro={`Signed in as ${data.user.email}. You will use this password from now on.`}>
      <SetPasswordForm />
    </AuthFrame>
  );
}
