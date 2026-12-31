import Link from 'next/link';
import type { Metadata } from 'next';
import { notFound } from 'next/navigation';
import { read } from '@/lib/core/queries';
import { projectOptions } from '@/lib/data';
import { fmtDateTime, fmtDay } from '@/lib/format';
import { Action } from '@/components/action';
import { Badge, Empty, Facts, PageHeader, Row, Section, StateBadge } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Report service' };
type Service = {
  runs: Array<{ on: string; started_at: string | null; finished_at: string | null; expected: number | null; published: number | null; on_time: number | null; complete: number | null; checked_at: string | null; first_state: string | null; state: string }>;
  failed: Array<{ id: string; on: string; scope: string; ref: string | null; error: string | null }>; jobs: Array<{ job: string; last_at: string; last_ok: boolean | null; error: unknown }>; push: { waiting: number; failed: number }; can_restore: boolean;
  exporters: Array<{ id: string; person: string; project: string | null; purpose: string; until: string | null }> | null;
};
const JOB: Record<string, string> = { tick: 'Reminders and daily run', check: 'Independent check' };
const SCOPE: Record<string, string> = { project: 'Project', process: 'Company process', case: 'Open case' };

export default async function ServicePage() {
  const v = await read<Service | null>('report_service');
  if (!v) notFound();
  const reason = [{ name: 'reason', label: 'Reason', type: 'textarea' as const, required: true }];
  return (
    <>
      <div><PageHeader title="Report service" actions={<Link className="tap inline-flex min-h-11 items-center text-sm font-semibold text-brand underline-offset-4 hover:underline" href="/reports">Daily reports</Link>}><p className="mt-2 max-w-2xl text-sm text-muted">Whether each daily run happened and is complete. This page shows no business content. Restoring a day never changes a report that was already published.</p></PageHeader></div>
      <Section title="Now" className="mb-5"><Facts items={[...Object.keys(JOB).map((k) => { const j = v.jobs.find((x) => x.job === k); return [JOB[k], j ? <span key={k}>{fmtDateTime(j.last_at)} <Badge tone={j.last_ok === false ? 'danger' : 'ok'}>{j.last_ok === false ? 'With errors' : 'Worked'}</Badge></span> : <span key={k} className="font-semibold text-danger">Never ran</span>] as [string, React.ReactNode]; }), ['Phone notices waiting', String(v.push.waiting)], ['Phone notices failed', String(v.push.failed)]]} /></Section>
      {v.failed.length ? <Section title="Reports not produced" count={v.failed.length} className="mb-5">{v.failed.map((f) => <Row key={f.id} className="flex flex-wrap items-start justify-between gap-3"><div><p className="font-semibold">{SCOPE[f.scope]} {f.ref} <span className="num font-normal text-muted">{fmtDay(f.on)}</span></p><p className="text-muted">{f.error}</p></div>{v.can_restore ? <Action label="Restore" operation="report.retry" base={{ report_id: f.id }} size="sm" fields={reason} /> : null}</Row>)}</Section> : null}
      <Section title="Daily runs" count={v.runs.length} className="mb-5">
        {v.runs.map((r) => <Row key={r.on} className="flex flex-wrap items-center justify-between gap-3"><div><p className="font-semibold">{fmtDay(r.on)}</p><p className="num text-muted">{r.expected !== null ? `${r.published ?? 0} of ${r.expected} published${r.on_time !== null ? `, ${r.on_time} on time` : ''}${r.complete !== null ? `, ${r.complete} complete` : ''}` : 'Nothing was produced'}{r.checked_at ? `. Checked ${fmtDateTime(r.checked_at)}` : ''}{r.first_state && r.first_state !== r.state ? '. Restored after a failure' : ''}</p></div><div className="flex items-center gap-2"><StateBadge kind="report_day" state={r.state} />{v.can_restore && ['absent', 'gaps'].includes(r.state) ? <Action label="Restore the day" operation="report.retry" base={{ business_date: r.on }} size="sm" description="Produces what is missing. Every report shows that it came late." fields={reason} /> : null}</div></Row>)}
      </Section>
      {v.exporters ? (
        <Section title="Who may export" count={v.exporters.length} action={<Action label="Allow a person" operation="access.grant" base={{ access_class: 'EXPORT' }} size="sm" description="The person can download reports and figures they may already read. Management can always export. Every export is recorded." fields={[{ name: 'person_id', label: 'Person', type: 'person', required: true }, { name: 'project_id', label: 'Only for this project', type: 'select', options: await projectOptions() }, { name: 'purpose', label: 'Purpose', required: true }, { name: 'valid_until', label: 'Until', type: 'datetime' }]} />}>
          {v.exporters.length === 0 ? <Empty>Only management can export.</Empty> : v.exporters.map((g) => <Row key={g.id} className="flex flex-wrap items-center justify-between gap-3"><div><p className="font-semibold">{g.person}</p><p className="text-muted">{g.project ?? 'All projects they may read'}. {g.purpose}{g.until ? `. Until ${fmtDateTime(g.until)}` : ''}</p></div><Action label="Withdraw" operation="access.revoke" base={{ grant_id: g.id }} size="sm" fields={reason} /></Row>)}
        </Section>
      ) : null}
    </>
  );
}
