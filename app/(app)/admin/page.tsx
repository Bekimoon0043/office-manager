import type { Metadata } from 'next';
import { redirect } from 'next/navigation';
import { getMe } from '@/lib/session';
import { createClient } from '@/lib/supabase/server';
import { fmtDate } from '@/lib/format';
import { Button } from '@/components/ui/button';
import { tileGrid } from '@/components/stock/shared';
import { PageHeader, RowLink, Section, StatTiles } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Administration' };

const BACKUP_NOTES: Record<string, string> = {
  failed: 'The backup could not be made. Try again in a few minutes.', busy: 'A backup is already being made. Try again in a few minutes.', refused: 'Only management can download a backup.',
};

export default async function AdminPage({ searchParams }: { searchParams: Promise<{ backup?: string }> }) {
  const me = await getMe();
  if (!(me.is_mgt || me.is_it || me.is_aud)) redirect('/');
  const supabase = await createClient();
  const { backup } = await searchParams;
  const [{ count: exceptions }, { count: unowned }, { count: openPolicies }, { data: last }] = await Promise.all([
    supabase.from('exceptions').select('id', { count: 'exact', head: true }).eq('state', 'open'),
    supabase.from('processes').select('id', { count: 'exact', head: true }).eq('is_active', true).is('owner_id', null),
    supabase.from('policy_settings').select('key', { count: 'exact', head: true }).eq('status', 'open'),
    me.is_mgt ? supabase.rpc('last_backup') : Promise.resolve({ data: null }),
  ]);
  const copy = last as { at: string; by: string } | null;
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
      {me.is_mgt ? (
        <Section title="Backup" className="mt-5">
          <div className="px-4 py-4">
            <p className="font-semibold">{copy ? <>Last downloaded <span className="num">{fmtDate(copy.at)}</span> by {copy.by}</> : 'No backup was downloaded yet'}</p>
            <p className="mt-1 max-w-2xl text-sm text-muted">One file with all records, logins, documents and photos. Download it once a week and keep it on a private drive. The other managers are told.</p>
            {backup && BACKUP_NOTES[backup] ? <p role="alert" className="mt-2 text-sm font-semibold text-danger">{BACKUP_NOTES[backup]}</p> : null}
            <form method="post" action="/api/backup" className="mt-3"><Button type="submit" variant="primary">Download backup</Button></form>
          </div>
        </Section>
      ) : null}
    </>
  );
}
