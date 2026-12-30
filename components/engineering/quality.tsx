import type { ProjectChoices } from '@/lib/data';
import type { EngineeringFile } from '@/lib/engineering';
import { Action } from '@/components/action';
import { Badge, Empty, Section, StateBadge } from '@/components/ui/display';
import { checkLine, DefectRow, DocRef, Impacts, InspectionRow, note, packageField, qualityFields, ReportDefect, RequestInspection, text } from './shared';

export function QualityView({ e, choices }: { e: EngineeringFile; choices: ProjectChoices }) {
  const { can, project: p } = e;
  const defects = e.defects ?? [], points = e.points ?? [], inspections = e.inspections ?? [];
  const open = defects.filter((d) => !d.closed_at), closed = defects.filter((d) => d.closed_at);
  return (
    <>
      <Section title="Open defects" count={open.length} className="mb-5" action={<ReportDefect projectId={p.id} choices={choices} size="sm" />}>{open.length ? open.map((d) => <DefectRow key={d.id} x={d} />) : <Empty>No defect is open.</Empty>}</Section>
      <Section title="Inspections and tests" count={inspections.length} className="mb-5">{inspections.length ? inspections.map((i) => <InspectionRow key={i.id} x={i} />) : <Empty>No inspection has been requested.</Empty>}</Section>
      <Section title="Quality plan" count={points.length} className="mb-5" action={can.member ? <Action label="Propose a check" size="sm" operation="quality.save" fields={qualityFields(p.id, choices, e.checkers)} description="The technical authority confirms it before it is used." /> : null}>
        {points.length ? points.map((q) => (
          <div key={q.id} id={q.id} className="scroll-mt-20 border-b border-rule px-4 py-3 text-sm">
            <div className="flex flex-wrap items-center gap-2"><span className="num text-muted">{q.package} · {q.code}</span>{q.ok ? <Badge tone="ok">Passed</Badge> : <StateBadge kind="quality_point" state={q.state} />}</div>
            <p className="mt-1 font-semibold">{q.title}</p>
            <p className="text-muted">{checkLine(q)} · reviewer {q.reviewer_name}</p>
            <p className="mt-1">Accepted when: {q.criterion}{q.unit ? ` (${q.unit})` : ''}</p>
            {q.activity || q.successor ? <p>{q.activity ? `Checks ${q.activity}. ` : ''}{q.successor ? <span className="font-semibold">{q.ok ? 'Released' : 'Holds'} {q.successor}</span> : null}</p> : null}
            {q.witness_party ? <p className="text-muted">Invite {q.witness_party}{q.notice_hours ? `, ${q.notice_hours} hours before` : ''}{q.witness_absence_rule ? `. If absent: ${q.witness_absence_rule}` : ''}</p> : null}
            {q.method ? <p>Method: <DocRef doc={q.method} /></p> : null}
            {q.exclusion_reason ? <p>Excluded by {q.decided_by_name}: {q.exclusion_reason}</p> : null}
            <div className="mt-2 flex flex-wrap gap-2 empty:hidden">
              {q.state === 'proposed' && can.tec && q.created_by !== can.me ? <Action label="Confirm" size="sm" variant="primary" operation="quality.decide" base={{ quality_point_id: q.id, outcome: 'confirm' }} confirm={`Confirm ${q.code} ${q.title} as part of the quality plan.`} /> : null}
              {q.state !== 'excluded' && can.tec && q.created_by !== can.me ? <Action label="Exclude" size="sm" operation="quality.decide" base={{ quality_point_id: q.id, outcome: 'exclude' }} description="A failed check cannot be excluded to clear the failure." fields={[note('Reason', true, 'reason')]} /> : null}
              {q.state !== 'excluded' && !q.used && can.member ? <Action label="Edit" size="sm" operation="quality.save" base={{ quality_point_id: q.id }} description="A changed check must be confirmed again." fields={qualityFields(p.id, choices, e.checkers, q as unknown as Record<string, unknown>)} /> : null}
              {q.state === 'active' && q.stage === 'test' && can.member && q.reviewer_id !== can.me ? <RequestInspection checks={[{ value: q.id, label: q.code, witness: q.witness_party, notice_hours: q.notice_hours }]} base={{}} label="Request test" /> : null}
            </div>
          </div>
        )) : <Empty>No check is planned yet.</Empty>}
        {points.some((q) => q.stage !== 'test' && q.state === 'active') ? <p className="px-4 py-3 text-sm text-muted">Factory and receiving checks are requested from the production lot. Installation checks are requested from the work front.</p> : null}
      </Section>
      <Section title="Software and settings" className="mb-5" action={can.member ? <Action label="Record a new build" size="sm" operation="quality.build" description="Earlier tests of this package are listed, so someone decides which must be repeated." fields={[packageField(choices.packages, '', true), text('build_version', 'Version', '', { required: true }), note('What changed')]} /> : null}>
        <Impacts items={e.impacts ?? []} can={can} empty="No test is affected by a new build." />
      </Section>
      {closed.length ? <Section title="Closed defects" count={closed.length}>{closed.map((d) => <DefectRow key={d.id} x={d} />)}</Section> : null}
    </>
  );
}
