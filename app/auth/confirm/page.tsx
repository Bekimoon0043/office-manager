import type { Metadata } from 'next';
import { redirect } from 'next/navigation';
import { AuthFrame } from '@/components/auth-frame';
import { Button } from '@/components/ui/button';
import { acceptLink } from './actions';

export const metadata: Metadata = { title: 'Welcome', referrer: 'no-referrer' };

/**
 * The one-time link that management hands over (first login or reset). Opening it does nothing yet: chat
 * programs open every link for a preview and would use it up. The button uses it.
 */
export default async function ConfirmPage({ searchParams }: { searchParams: Promise<{ token_hash?: string; type?: string }> }) {
  const { token_hash: token, type } = await searchParams;
  if (typeof token !== 'string' || typeof type !== 'string') redirect('/login?error=link');
  return (
    <AuthFrame title="Welcome to Luxurycon" intro="This link signs you in once. You choose your password next." foot="Was this link not meant for you? Close the page and tell management.">
      <form action={acceptLink} className="mt-6">
        <input type="hidden" name="token_hash" value={token} /><input type="hidden" name="type" value={type} />
        <Button type="submit" variant="primary" size="block">Continue</Button>
      </form>
    </AuthFrame>
  );
}
