import Link from 'next/link';
import { notFound } from 'next/navigation';
import { getMe } from '@/lib/session';
import { peopleNames } from '@/lib/data';
import { createClient } from '@/lib/supabase/server';
import { fmtDateTime, fmtDay, fmtNumber } from '@/lib/format';
import { RecordStep } from '@/components/engineering/record';
import { Action } from '@/components/action';
import { Badge, Empty, Facts, PageHeader, Row, Section, Split, StateBadge } from '@/components/ui/display';

import { Button } from '@/components/ui/button';

export const metadata = { title: 'Daily log' };

export default async function LogPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const me = await getMe();
  const supabase = await createClient();
  const { data: l } = await supabase.from('daily_logs').select('*').eq('id', id).maybeSingle();
  if (!l) notFound();
  const names = await peopleNames();
  const [{ data: project }, { data: process }, { data: packages }] = await Promise.all([
    l.project_id ? supabase.from('projects').select('id, ref, name, pm_id').eq('id', l.project_id).maybeSingle() : Promise.resolve({ data: null }),
    l.process_id ? supabase.from('processes').select('id, name, owner_id, backup_id').eq('id', l.process_id).maybeSingle() : Promise.resolve({ data: null }),
    l.project_id ? supabase.from('work_packages').select('id, code, name, unit').eq('project_id', l.project_id) : Promise.resolve({ data: [] }),
  ]);
  const reviewerId = (project?.pm_id ?? process?.owner_id ?? null) as string | null;
  const canReview = l.state === 'submitted' && l.author_id !== me.person.id && (reviewerId === me.person.id || process?.backup_id === me.person.id || me.is_mgt);
  const pkg = new Map((packages ?? []).map((w) => [w.id as string, w]));
  const quantities = (Array.isArray(l.quantities) ? l.quantities : []) as Array<{ package_id: string; quantity: number; note?: string }>;

  return (
    <>
      <PageHeader
        back={{ href: '/reports?view=logs', label: 'Site and office logs' }}
        kicker={`${l.ref} · ${fmtDay(l.report_date)}`}
        title={project ? `${project.ref} ${project.name}` : process?.name ?? 'Daily log'}
        state={<><StateBadge kind="log" state={l.state} />{l.is_late ? <Badge tone="warn">Entered after the cutoff</Badge> : null}</>}
      />
      <RecordStep
        text={canReview ? 'Accept this log or return it to its author.' : l.state === 'returned' && l.author_id === me.person.id ? 'Submit a corrected log for the same day.' : l.state === 'submitted' ? `Waiting for review by ${reviewerId ? names.get(reviewerId) ?? 'the owner' : 'the owner. None is named'}.`
          : l.state === 'accepted' ? `Accepted by ${l.reviewed_by ? names.get(l.reviewed_by) ?? 'the owner' : 'the owner'}.`
            : 'Returned. The author submits a corrected log for the same day.'}
        idle={l.state === 'accepted'}
        mine={canReview || (l.state === 'returned' && l.author_id === me.person.id)}
      >
        {canReview ? (
          <>
            <Action label="Accept log" operation="log.review" base={{ log_id: l.id, outcome: 'accept' }} variant="primary" confirm="Accept this log as the record of the day? Quantities stay reported figures until the work is accepted." />
            <Action label="Return" operation="log.review" base={{ log_id: l.id, outcome: 'return' }} fields={[{ name: 'note', label: 'What must be corrected', type: 'textarea', required: true }]} />
          </>
        ) : l.state === 'returned' && l.author_id === me.person.id ? (
          <Button asChild><Link href={`/reports/log?${l.project_id ? `project=${l.project_id}` : `process=${l.process_id}`}`}>Write the corrected log</Link></Button>
        ) : null}
      </RecordStep>

      <Split side={<Section title="Details">
        <Facts items={[
          ['Author', names.get(l.author_id)],
          ['Received', fmtDateTime(l.received_at)],
          ['Type', l.log_type],
          ['Location', l.location],
          ['Shift', l.shift],
          ['People on site', l.crew_total != null ? String(l.crew_total) : null],
          ['Project', project ? <Link key="p" className="font-medium underline underline-offset-4" href={`/projects/${project.id}`}>{project.ref}</Link> : null],
          ['Review note', l.review_note],
        ]} />
      </Section>}>
      <Section title="Log">
        {l.no_activity ? <Empty>No activity confirmed</Empty> : null}
        {[['Work completed', l.work_done], ['Equipment', l.equipment], ['Materials', l.materials], ['Problems and instructions', l.issues], ['Next working day', l.tomorrow]].map(([k, v]) => v ? (
          <Row key={k as string}><p className="text-muted">{k}</p><p className="whitespace-pre-wrap">{v}</p></Row>
        ) : null)}
      </Section>

      {quantities.length ? (
        <Section title="Reported quantities" count={quantities.length}>
          <ul>
            {quantities.map((q, i) => {
              const w = pkg.get(q.package_id);
              return <Row as="li" key={i} className="flex justify-between gap-3"><span>{w ? `${w.code} ${w.name}` : 'Package'}</span><span className="num">{fmtNumber(q.quantity, 2)} {w?.unit ?? ''}</span></Row>;
            })}
          </ul>
          <p className="px-4 py-2 text-sm text-muted">Reported by the author. Progress changes only when a reviewer accepts submitted work.</p>
        </Section>
      ) : null}
      </Split>
    </>
  );
}
