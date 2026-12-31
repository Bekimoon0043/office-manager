import Link from 'next/link';
import { cookies } from 'next/headers';
import { getMe } from '@/lib/session';
import { createClient } from '@/lib/supabase/server';
import { DirectoryProvider, type DirectoryDivision, type DirectoryPerson } from '@/components/directory';
import { BottomNav, DeskBar, SideNav, TopBar } from '@/components/shell';
import { InboxLive } from '@/components/inbox-live';
import { MotionProvider } from '@/components/motion/provider';
import { FocusTitle } from '@/components/focus-title';
import { lacksTwoStep } from '@/components/two-step-notice';
import { roleProfile } from '@/lib/role-profile';

export const dynamic = 'force-dynamic';

export default async function AppLayout({ children }: { children: React.ReactNode }) {
  const me = await getMe();
  const supabase = await createClient();
  const [people, divisions, rollout, growth] = await Promise.all([
    supabase.from('people').select('id, full_name, job_title, primary_division_id').eq('status', 'active').eq('is_service_account', false).order('full_name'),
    supabase.from('divisions').select('id, code, name').eq('is_active', true).order('name'),
    supabase.rpc('rollout_mine'),
    supabase.rpc('growth_mine'),
  ]);
  const directory = {
    meId: me.person.id,
    people: (people.data ?? []).map((p): DirectoryPerson => ({ id: p.id, name: p.full_name, job_title: p.job_title, division_id: p.primary_division_id })),
    divisions: (divisions.data ?? []) as DirectoryDivision[],
  };
  const role = roleProfile(me);
  const flags = { admin: me.is_mgt || me.is_it || me.is_aud, rollout: rollout.data === true, growth: growth.data, unread: me.unread, roleCode: role.code };
  const authorities = [me.is_mgt && 'Management', me.is_tec && 'Technical authority', me.is_fin && 'Financial authority'].filter(Boolean).join(' · ');

  const small = (await cookies()).get('rail')?.value === 'small';

  return (
    <DirectoryProvider value={directory}>
    <MotionProvider>
      <FocusTitle />
      {/* the router gives focus to the first element of a redirected page; that must not be the link itself */}
      <div><a href="#content" className="sr-only focus:not-sr-only focus:fixed focus:top-2 focus:left-2 focus:z-50 focus:rounded-sm focus:bg-raised focus:px-4 focus:py-3 focus:font-semibold focus:text-ink focus:shadow-panel">
        Skip to content
      </a></div>
      <div className="flex min-h-dvh">
        <SideNav flags={flags} startCollapsed={small} />
        <div className="flex min-w-0 flex-1 flex-col">
          <TopBar flags={flags} />
          <DeskBar flags={flags} name={me.person.name} authorities={authorities} askTwoStep={lacksTwoStep(me)} />
          <main id="content" className="mx-auto w-full max-w-[80rem] flex-1 px-3 pt-5 pb-28 has-[[data-wide]]:max-w-[96rem] sm:px-5 lg:px-8 lg:pt-7 lg:pb-12 print:max-w-none print:p-0">
            <noscript><p className="card mb-5 rounded-lg px-4 py-3 text-sm">JavaScript is switched off in this browser. You can read every page, but buttons and forms need it.</p></noscript>
            {children}
          </main>
          <footer className="hidden border-t border-rule px-8 py-3 text-xs text-muted lg:block print:hidden">
            <Link href="/routing" className="underline-offset-4 hover:underline">Who decides what today</Link>
          </footer>
        </div>
      </div>
      <BottomNav flags={flags} />
      <InboxLive personId={me.person.id} />
    </MotionProvider>
    </DirectoryProvider>
  );
}
