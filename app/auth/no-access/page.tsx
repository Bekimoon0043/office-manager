import type { Metadata } from 'next';
import { signOut } from '@/app/login/actions';
import { Button } from '@/components/ui/button';
import { AuthFrame } from '@/components/auth-frame';

export const metadata: Metadata = { title: 'No access' };

export default function NoAccessPage() {
  return (
    <AuthFrame
      title="This login has no active Luxurycon account"
      intro="Your sign-in worked, but it is not linked to an active employee record, or the record has been suspended. Management confirms employment and access. Ask them to check your account."
    >
      <form action={signOut} className="mt-5">
        <Button type="submit" variant="secondary">Sign out</Button>
      </form>
    </AuthFrame>
  );
}
