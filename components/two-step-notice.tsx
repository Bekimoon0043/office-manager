import Link from 'next/link';
import { ShieldCheck } from 'lucide-react';
import type { Me } from '@/lib/session';

/** Who decides money, access or company records and still signs in with a password only. */
export const lacksTwoStep = (me: Me) => !me.two_step && (me.is_mgt || me.is_fin || me.is_it || me.roles.some((r) => r.role === 'ACC'));

/** In full on Home. Other pages show a small shield in the top bar. */
export function TwoStepNotice() {
  return (
    <p className="mb-5 flex gap-3 rounded-lg border border-gold/50 bg-gold-soft px-4 py-3 text-sm print:hidden">
      <ShieldCheck className="mt-px size-4.5 shrink-0 text-gold-ink" aria-hidden="true" />
      <span>Your role decides money, access or company records. <Link href="/security" className="font-semibold underline underline-offset-4">Set up two-step sign-in</Link> so a stolen password is not enough.</span>
    </p>
  );
}
