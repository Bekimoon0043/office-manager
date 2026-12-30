import { fmtDate } from '@/lib/format';
import type { ProjectChoices } from '@/lib/data';
import type { EngineeringFile, FrontDetail } from '@/lib/engineering';
import { Action, type FieldSpec, type Option } from '@/components/action';
import { Badge, Empty, Row, RowLink, Section } from '@/components/ui/display';
import { blockedText, DefectRow, DocRef, InspectionRow, packageField, pick, text } from './shared';

export function frontFields(documents: Option[], activities: Option[], packages: Option[] | null, v?: FrontDetail): FieldSpec[] {
  return [
    ...(packages ? [packageField(packages, '', true)] : []), text('name', 'Work', v?.front.name, { required: true }), text('location', 'Exact place', v?.front.location, { required: true, help: 'Drawings must be issued for this place.' }), pick('activity_id', 'Activity', activities, { defaultValue: v?.front.activity_id ?? '' }),
    { name: 'lead_id', label: 'Crew lead', type: 'person', required: true, defaultValue: v?.front.lead_id ?? '' }, text('crew', 'Crew', v?.front.crew), { name: 'document_ids', label: 'Drawings and methods used here', type: 'multiselect', options: documents, defaultValue: v?.documents.map((d) => d.id) ?? [] },
  ];
}

export function WorkView({ e, choices }: { e: EngineeringFile; choices: ProjectChoices }) {
  const fronts = e.fronts ?? [];
  return (
    <Section title="Work fronts" count={fronts.length} action={e.can.manager ? <Action label="Open a work front" size="sm" operation="front.save" redirectTo="/engineering/fronts/{front_id}" fields={frontFields(choices.documents, choices.activities, choices.packages)} /> : null}>
      {fronts.length ? fronts.map((f) => (
        <RowLink key={f.id} href={`/engineering/fronts/${f.id}`} refText={`${f.ref} · ${f.package}`} title={`${f.name}, ${f.location}`} meta={<><span>Crew lead {f.lead}</span>{f.points?.total ? <span className="num">{f.points.accepted} of {f.points.total} positions accepted{f.points.waiting ? `, ${f.points.waiting} to verify` : ''}{f.points.failed ? `, ${f.points.failed} failed` : ''}</span> : null}{f.state === 'open' && f.blockers.length ? blockedText(f.blockers) : null}</>}
          right={f.state === 'closed' ? <Badge>Closed</Badge> : f.blockers.length ? <Badge tone="danger">Not ready</Badge> : <Badge tone="ok">Ready</Badge>} />
      )) : <Empty>No work front is open.</Empty>}
    </Section>
  );
}

/** What the crew can do now, what stops the rest, and who clears it. */
export function ReadyView({ e }: { e: EngineeringFile }) {
  const fronts = e.fronts ?? [], ahead = e.lookahead ?? [], docs = e.documents ?? [];
  const base = `/projects/${e.project.id}/engineering`;
  return (
    <>
      <Section title="Work fronts" count={fronts.length} className="mb-5">
        {fronts.length ? fronts.map((f) => <RowLink key={f.id} href={`/engineering/fronts/${f.id}`} emphasis={!f.blockers.length && Boolean(f.open)} refText={f.ref} title={`${f.name}, ${f.location}`} meta={<>{f.blockers.length ? blockedText(f.blockers) : <span>Crew lead {f.lead}</span>}</>} right={<>{f.blockers.length ? <Badge tone="danger">Not ready</Badge> : <Badge tone="ok">Ready</Badge>}{f.open ? <span className="num text-muted">{f.open} to fit</span> : null}</>} />) : <Empty>No work front is open.</Empty>}
      </Section>
      <Section title={`Activities until ${fmtDate(e.lookahead_until)}`} count={ahead.length} className="mb-5">
        {ahead.length ? ahead.map((a) => <RowLink key={a.id} href={`${base}?view=programme#${a.id}`} refText={a.code} title={a.name} meta={<><span>{a.owner}</span>{a.blockers.length ? blockedText(a.blockers) : null}</>} right={<>{a.state === 'active' ? <Badge tone="info">In progress</Badge> : a.blockers.length ? <Badge tone="danger">Blocked</Badge> : <Badge tone="ok">Can start</Badge>}<span className={`num ${a.forecast_finish > a.planned_finish ? 'font-semibold text-danger' : 'text-muted'}`}>{fmtDate(a.forecast_start)} to {fmtDate(a.forecast_finish)}</span></>} />) : <Empty>No activity starts in this period.</Empty>}
      </Section>
      <Section title="Open defects" count={e.defects?.length ?? 0} className="mb-5">{e.defects?.length ? e.defects.map((d) => <DefectRow key={d.id} x={d} />) : <Empty>No defect is open.</Empty>}</Section>
      <Section title="Inspections and tests due" count={e.inspections?.length ?? 0} className="mb-5">{e.inspections?.length ? e.inspections.map((i) => <InspectionRow key={i.id} x={i} />) : <Empty>No inspection is waiting.</Empty>}</Section>
      <Section title="Documents that cannot be released yet" count={docs.length}>
        {docs.length ? docs.map((d) => <Row key={d.document.id}><p><DocRef doc={d.document} /></p><p className="mt-1">{blockedText(d.blockers)}</p></Row>) : <Empty>No document is held by a missing value, question or change.</Empty>}
      </Section>
    </>
  );
}
