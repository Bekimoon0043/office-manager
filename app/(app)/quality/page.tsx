import type { Metadata } from 'next';
import Link from 'next/link';
import { projectOptions } from '@/lib/data';
import { fmtDateTime, fmtRelative } from '@/lib/format';
import { getMe } from '@/lib/session';
import { read } from '@/lib/core/queries';
import type { QualityOverview } from '@/lib/engineering';
import { Action } from '@/components/action';
import { StateChart } from '@/components/graphs/state-chart';
import { DefectRow, InspectionRow, note, pick } from '@/components/engineering/shared';
import { LinkPending } from '@/components/link-pending';
import { AttentionRing } from '@/components/motion/attention-ring';
import { Button } from '@/components/ui/button';
import { Empty, NextStep, PageHeader, Section, StatTiles, Tabs } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Quality' };

export default async function QualityPage({ searchParams }: { searchParams: Promise<{ view?: string }> }) {
  const view = (await searchParams).view === 'closed' ? 'closed' : 'open';
  const [me, q, projects] = await Promise.all([getMe(), read<QualityOverview>('quality_overview'), projectOptions()]);
  const figures: Array<[number, string]> = [[q.defects.length, 'open defects'], [q.failed_30, 'failed or partial results in 30 days'], [q.questions_overdue, 'unanswered questions past their date'], [q.late_activities, 'activities expected to finish late']];
  // look here first: an unsafe defect, then an inspection past its time, then the oldest open defect
  const late = q.inspections.filter((i) => !i.result && !['pending', 'cancelled'].includes(i.state) && Date.parse(i.planned_at) < Date.now()).sort((a, b) => a.planned_at.localeCompare(b.planned_at))[0];
  const open = [...q.defects].sort((a, b) => a.reported_at.localeCompare(b.reported_at)), urgent = open.find((d) => d.urgent), defect = urgent ?? (late ? undefined : open[0]);
  const holder = defect ? (defect.state === 'ready' ? defect.verifier : defect.lead) : late?.reviewer ?? null, mine = holder === me.person.name;
  const first = defect ? {
    href: `/quality/defects/${defect.id}`, button: 'Open the defect', since: `Reported ${fmtRelative(defect.reported_at)}`, exact: defect.reported_at, overdue: false,
    text: `${urgent ? 'Unsafe or getting worse' : defect.state === 'ready' ? 'Repaired, to be verified' : 'Oldest open defect'}: ${defect.title}`,
  } : late ? { href: `/quality/inspections/${late.id}`, button: 'Open the inspection', since: `Was planned ${fmtRelative(late.planned_at)}`, exact: late.planned_at, overdue: true, text: `Inspection without a result: ${late.check}` } : null;
  return (
    <>
      <div>
        <PageHeader title="Quality" actions={projects.length ? (
          <Action label="Report a defect" variant="primary" operation="defect.report" redirectTo="/quality/defects/{defect_id}" description="State what you saw. The cause can stay open. If anyone is in danger, stop the work and call for help first." fields={[
            pick('project_id', 'Project', projects, { required: true, defaultValue: projects.length === 1 ? projects[0].value : '' }), { name: 'title', label: 'What is wrong', required: true }, { name: 'location', label: 'Exact place', required: true }, note('What you observed', true, 'observation'), { name: 'urgent', label: 'It is unsafe or getting worse', type: 'checkbox' },
          ]} />
        ) : undefined} />
        <StatTiles items={figures.map(([n, label]) => ({ label: label.charAt(0).toUpperCase() + label.slice(1), value: n }))} />
      </div>
      <Tabs current={view} tabs={[{ key: 'open', label: 'Open', href: '/quality', count: q.defects.length + q.inspections.length }, { key: 'closed', label: 'Closed defects', href: '/quality?view=closed' }]} />
      {view === 'closed' ? <Section>{q.closed.length ? q.closed.map((d) => <DefectRow key={d.id} x={d} project={q.projects[d.project_id]} />) : <Empty>No defect has been closed.</Empty>}</Section> : <>
        {first ? (
          <AttentionRing on={first.overdue}>
            <NextStep mine={mine} label="Look here first" holder={holder ?? 'nobody yet'} text={first.text}>
              <Button asChild variant={mine ? 'primary' : 'secondary'}><Link href={first.href} className="relative">{first.button}<LinkPending /></Link></Button>
              <span className={`num self-center px-2 text-sm ${first.overdue ? 'font-semibold text-danger' : 'text-muted'}`} title={fmtDateTime(first.exact)}>{first.since}</span>
            </NextStep>
          </AttentionRing>
        ) : null}
        {q.defects.length + q.inspections.length > 1 ? (
          <div className="grid gap-x-5 lg:grid-cols-2">
            {q.defects.length > 1 ? <StateChart title="Open defects by step" kind="defect" unit={['defect', 'defects']} states={q.defects.map((d) => d.state)} /> : null}
            {q.inspections.length > 1 ? <StateChart title="Inspections and tests by step" kind="inspection" unit={['inspection', 'inspections']} states={q.inspections.map((i) => i.state)} /> : null}
          </div>
        ) : null}
        <Section title="Open defects" count={q.defects.length} className="mb-5">{q.defects.length ? q.defects.map((d) => <DefectRow key={d.id} x={d} project={q.projects[d.project_id]} />) : <Empty>No defect is open.</Empty>}</Section>
        <Section title="Inspections and tests" count={q.inspections.length}>{q.inspections.length ? q.inspections.map((i) => <InspectionRow key={i.id} x={i} project={q.projects[i.project_id]} />) : <Empty>No inspection is waiting.</Empty>}</Section>
      </>}
    </>
  );
}
