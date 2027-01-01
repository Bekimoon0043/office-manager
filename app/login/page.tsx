import type { Metadata } from 'next';
import { LoginForm } from './login-form';
import { FormError } from '@/components/ui/form';
import { AuthFrame } from '@/components/auth-frame';

export const metadata: Metadata = { title: 'Sign in' };

export default async function LoginPage({ searchParams }: { searchParams: Promise<{ next?: string; error?: string }> }) {
  const sp = await searchParams;
  const configured = Boolean(process.env.NEXT_PUBLIC_SUPABASE_URL
    && (process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY || process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY));
  return (
    <AuthFrame title="Sign in" foot="Accounts are issued by management. If you have no login, ask management for one.">
      {!configured ? (
        <FormError className="mt-4">The application is not connected to its data service yet. Set NEXT_PUBLIC_SUPABASE_URL and NEXT_PUBLIC_SUPABASE_ANON_KEY (see docs/railway.md).</FormError>
      ) : (
        <LoginForm next={sp.next ?? '/'} linkError={sp.error === 'link'} />
      )}
    </AuthFrame>
  );
}
