import Link from 'next/link';
import type { Metadata } from 'next';
import { getMe } from '@/lib/session';
import { createClient } from '@/lib/supabase/server';
import { signOut } from '@/app/login/actions';
import { MenuList } from '@/components/shell';
import { ThemeChoice } from '@/components/theme-choice';
import { Button } from '@/components/ui/button';
import { PushToggle } from '@/components/push-toggle';
import { PageHeader } from '@/components/ui/display';
import { roleProfile } from '@/lib/role-profile';

export const metadata: Metadata = { title: 'Menu' };

export default async function MenuPage() {
  const [me, supabase] = await Promise.all([getMe(), createClient()]);
  const [rollout, growth] = await Promise.all([supabase.rpc('rollout_mine'), supabase.rpc('growth_mine')]);
  const authorities = [me.is_mgt && 'Management', me.is_tec && 'Technical authority', me.is_fin && 'Financial authority'].filter(Boolean).join(' · ');
  const role = roleProfile(me);
  return (
    <>
       <PageHeader title="Menu" kicker={`${me.person.name} · ${role.name}${authorities ? ` · ${authorities}` : ''}`} />
       <MenuList flags={{ admin: me.is_mgt || me.is_it || me.is_aud, rollout: rollout.data === true, growth: growth.data, unread: me.unread, roleCode: role.code }} />
      <h2 className="mt-6 mb-2 text-sm text-muted">Account</h2>
      <div className="card overflow-hidden rounded-lg">
        <Link href="/security" className="tap flex min-h-13 items-center px-4 font-medium hover:bg-sunken focus-visible:-outline-offset-2">My account and two-step sign-in</Link>
        <div className="border-t border-rule px-4 py-4"><ThemeChoice /></div>
        <PushToggle />
        <form action={signOut} className="border-t border-rule px-4 py-4">
          <Button type="submit" variant="secondary">Sign out</Button>
        </form>
      </div>
    </>
  );
}
