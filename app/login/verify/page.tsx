import type { Metadata } from 'next';
import { redirect } from 'next/navigation';
import { createClient } from '@/lib/supabase/server';
import { signOut } from '@/app/login/actions';
import { Button } from '@/components/ui/button';
import { VerifyForm } from './verify-form';
import { AuthFrame } from '@/components/auth-frame';

export const metadata: Metadata = { title: 'Enter your code' };

export default async function VerifyPage({ searchParams }: { searchParams: Promise<{ next?: string }> }) {
  const sp = await searchParams;
  const supabase = await createClient();
  const { data } = await supabase.auth.getUser();
  if (!data.user) redirect('/login');
  const { data: level } = await supabase.auth.mfa.getAuthenticatorAssuranceLevel();
  if (level && level.currentLevel === level.nextLevel) redirect('/');
  return (
    <AuthFrame title="Enter your code" intro="Open your authenticator app and enter the 6 digits it shows for Luxurycon." foot="Lost your phone? Ask a manager to remove two-step sign-in from your login.">
      <VerifyForm next={sp.next ?? '/'} />
      <form action={signOut} className="mt-2"><Button type="submit" variant="quiet" className="px-0">Sign out</Button></form>
    </AuthFrame>
  );
}
