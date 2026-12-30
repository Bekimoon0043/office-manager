import type { Metadata } from 'next';
import { redirect } from 'next/navigation';
import { getMe } from '@/lib/session';
import { createClient } from '@/lib/supabase/server';
import { tileGrid } from '@/components/stock/shared';
import { PageHeader, RowLink, Section, StatTiles } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Administration' };

export default async function AdminPage() {
  const me = await getMe();
  if (!(me.is_mgt || me.is_it || me.is_aud)) redirect('/');
  const supabase = await createClient();
  const [{ count: exceptions }, { count: unowned }, { count: openPolicies }] = await Promise.all([
    supabase.from('exceptions').select('id', { count: 'exact', head: true }).eq('state', 'open'),
    supabase.from('processes').select('id', { count: 'exact', head: true }).eq('is_active', true).is('owner_id', null),
    supabase.from('policy_settings').select('key', { count: 'exact', head: true }).eq('status', 'open'),
  ]);
  return (
    <>
      <PageHeader title="Administration" />
      <StatTiles label="What needs attention" className={tileGrid(3)} items={[
        { label: 'Open exceptions', value: exceptions ?? 0, tone: exceptions ? 'danger' : undefined, href: '/admin/exceptions' },
        { label: 'Processes without an owner', value: unowned ?? 0, tone: unowned ? 'danger' : undefined, href: '/admin/processes' },
        { label: 'Undecided policy settings', value: openPolicies ?? 0, tone: openPolicies ? 'warn' : undefined, href: '/admin/policies' },
      ]} />
      <Section>
        {me.is_mgt || me.is_it ? <RowLink href="/admin/people" title="People, roles and logins" meta={<span>Register employees, grant and remove roles, issue first-login links, deactivate leavers.</span>} /> : null}
        <RowLink href="/routing" title="Who decides" meta={<span>Technical and financial routing, temporary cover and one-off alternates.</span>} />
        <RowLink href="/admin/exceptions" title="Exceptions" meta={<span>Work without an owner, decisions nobody can take, missed reports.</span>} right={<span className={`num ${exceptions ? 'font-semibold text-danger' : ''}`}>{exceptions ?? 0} open</span>} />
        <RowLink href="/admin/processes" title="Company processes" meta={<span>The six virtual administration processes, each with an owner and a backup.</span>} right={unowned ? <span className="num font-semibold text-danger">{unowned} without owner</span> : null} />
        <RowLink href="/rollout" title="Rollout" meta={<span>Moving work and records to this platform: tests, training, the decision and the start.</span>} />
        <RowLink href="/admin/policies" title="Policy settings" meta={<span>Clocks, cutoffs, evidence enforcement and the decisions the specification leaves to management.</span>} right={openPolicies ? <span className="num font-semibold text-warn">{openPolicies} undecided</span> : null} />
        <RowLink href="/admin/audit" title="Audit trail" meta={<span>Every recorded event and every refused attempt.</span>} />
      </Section>
    </>
  );
}
