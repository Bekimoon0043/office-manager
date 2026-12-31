import Link from 'next/link';
import { notFound } from 'next/navigation';
import { projectChoices, readableIds } from '@/lib/data';
import { fmtDateTime, fmtNumber } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { CAUSES, FIXES, opts, type DefectDetail } from '@/lib/engineering';
import { Expandable } from '@/components/motion/expandable';
import { RecordStep } from '@/components/engineering/record';
import { Action } from '@/components/action';
import { GateList, History } from '@/components/decision';
import { DocRef, InspectionRow, LINK, note, pick, ReportDefect, text, upload } from '@/components/engineering/shared';
import { ProjectLink } from '@/components/project-link';
import { Badge, Facts, Notice, PageHeader, Row, Section, Split, StateBadge } from '@/components/ui/display';

import { Button } from '@/components/ui/button';

export const metadata = { title: 'Defect' };

export default async function DefectPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = /^[0-9a-f-]{36}$/i.test(id) ? await read<DefectDetail | null>('get_defect', { p_id: id }) : null;
  if (!d) notFound();
  const { defect: x, can, review } = d;
  const base = { defect_id: x.id };
  const pid = d.project.id;
  const deciding = review?.request.state === 'open' && review.gates.some((g) => g.can_decide);
  const leads = can.manager || can.tec || x.lead_id === can.me;
  const mine = deciding || (leads && ['reported', 'contained'].includes(x.state)) || Boolean(can.verify);
  const step = !mine ? d.next.text : deciding ? 'Decide the concession.' : x.state === 'reported' ? 'Contain the defect: state what is affected and what is on hold.' : can.assign ? 'Decide what will be done and assign it.' : can.retest ? 'Request the retest of the failed check.' : can.verify ? 'Check the correction, then close the defect or send it back.' : d.next.text;
  // a named verifier from outside the project sees this defect, not the rest of the project
  const [choices, inProject, checks, before] = await Promise.all([projectChoices(pid), readableIds('projects', [pid]), readableIds('inspections', [x.inspection?.id, d.retest?.id]), readableIds('defects', [x.recurrence?.id])]);
  const member = inProject.has(pid);
  const link = (open: boolean, href: string, label: string) => (open ? <Link className={LINK} href={href}>{label}</Link> : label);
  const contain = <Action label={x.state === 'reported' ? 'Contain the defect' : 'Update the scope and cause'} variant={x.state === 'reported' ? 'primary' : 'secondary'} operation="defect.contain" base={base} fields={[
          text('containment', 'What was done to stop it spreading', x.containment, { type: 'textarea', required: true }), text('extent', 'What else may be affected', x.extent, { type: 'textarea' }), text('cause', 'Cause', x.cause, { type: 'textarea', help: 'Leave empty until it is known.' }), pick('cause_class', 'Kind of cause', opts(CAUSES), { defaultValue: x.cause_class ?? '' }),
          text('schedule_effect', 'Effect on time', x.schedule_effect, { type: 'textarea' }), pick('successor_id', 'Later work that must wait', d.activities, { defaultValue: x.successor_id ?? '', help: x.successor_id ? 'Only a reviewer or the technical authority can change this hold.' : undefined }), { name: 'commercial_event', label: 'It may change cost or be a claim', type: 'checkbox', defaultValue: x.commercial_event }, { name: 'lead_id', label: 'Who leads it', type: 'person', defaultValue: x.lead_id },
        ]} />;
  return (
    <>
      <div>
        <PageHeader back={{ href: '/quality', label: 'Quality' }} kicker={<><span className="num">{x.ref}</span> · {x.location}</>} title={x.title} state={<>{x.urgent && !x.closed_at ? <Badge tone="danger">Urgent</Badge> : null}<StateBadge kind="defect" state={x.state} /></>} />
        {x.holds && !x.closed_at ? <Notice tone="danger" title="Later work is on hold">{x.holds} cannot start until this defect is closed.</Notice> : null}
        {x.concession_note ? <Notice tone="gold" title={x.disposition === 'concession' && x.state === 'closed' ? 'Closed under a concession' : 'Concession request'}>{x.concession_note} <DocRef doc={x.concession_document} /></Notice> : null}
        {x.residual_note ? <Notice tone="gold" title="The client agreed to an open item">{x.residual_note} <DocRef doc={x.residual_document} /></Notice> : null}
      </div>
      <RecordStep text={step} holder={d.next.holder_names} idle={Boolean(x.closed_at) || x.state === 'no_defect'} mine={mine} ring={deciding}>
        {deciding ? <Button asChild><a href="#decision">Go to the decision</a></Button> : null}
        {can.contain && x.state === 'reported' ? contain : null}
        {can.assign ? <Action label="Assign the correction" variant="primary" operation="defect.assign" base={base} description="Opens a task for the person who corrects it. Someone else verifies." fields={[
          pick('disposition', 'What will be done', opts(FIXES).filter((o) => o.value !== 'concession' && (o.value !== 'rejection' || Boolean(x.lot))), { required: true }), note('Instructions', true, 'instructions'), { name: 'owner_id', label: 'Who corrects it', type: 'person', required: true }, pick('verifier_id', 'Who verifies it', d.checkers.filter((c) => c.value !== can.me), { required: true, help: 'Not the person who corrects it or who assigns it.' }), text('due_at', 'Due', '', { type: 'datetime', required: true }),
        ]} /> : null}
        {can.retest && x.inspection ? <Action label="Request the retest" variant="primary" operation="inspection.request" base={{ retest_of_id: x.inspection.id }} redirectTo="/quality/inspections/{inspection_id}" fields={[text('planned_at', 'Planned visit', '', { type: 'datetime', required: true }), ...(x.lot ? [text('quantity', 'Quantity presented', x.quantity, { type: 'number', required: true })] : []), note('How the witness was given notice, if one is invited', false, 'notice_evidence')]} /> : null}
        {can.verify ? <>
          <Action label="Close: the correction is right" variant="primary" operation="defect.verify" base={{ ...base, outcome: 'accept' }} fields={[note('What you checked'), upload(pid, 'document_id', 'Evidence of your check', 'FILE.A56'), text('preventive', 'How to stop it happening again', '', { type: 'textarea' })]} />
          <Action label="Not corrected" operation="defect.verify" base={{ ...base, outcome: 'fail' }} fields={[note('What is still wrong'), upload(pid, 'document_id', 'Evidence', 'FILE.A56')]} />
        </> : null}
      </RecordStep>
      <Split side={<>
        <Section title="Details">
          <Facts items={[
            ['Project', <ProjectLink key="p" project={d.project} />], ['Reported', `${x.reporter ?? 'The platform'}, ${fmtDateTime(x.reported_at)}`], ['Seen', fmtDateTime(x.observed_at)], ['Work package', x.package], ['Requirement', x.criterion], ['Quantity', x.quantity !== null ? fmtNumber(x.quantity) : null], ['Photo or record', x.document ? <DocRef key="d" doc={x.document} files /> : null],
            ['From inspection', x.inspection ? link(checks.has(x.inspection.id), `/quality/inspections/${x.inspection.id}`, x.inspection.ref) : null], ['Lot', x.lot ? link(member, `/engineering/lots/${x.lot.id}`, `${x.lot.ref} ${x.lot.name}`) : null], ['Position', x.point ? link(member, `/engineering/fronts/${x.point.front_id}#points`, x.point.code) : null], ['Happened before', x.recurrence ? link(before.has(x.recurrence.id), `/quality/defects/${x.recurrence.id}`, x.recurrence.ref) : null],
          ]} />
        </Section>
        <Section title="History" count={d.history.length}><History events={d.history} /></Section>
      </>}>
        {review ? <Section id="decision" title="Concession decision"><GateList approval={review} /></Section> : null}
        <Section title="Observation">
          <Row className="whitespace-pre-wrap">{x.observation}</Row>
        </Section>
        {(can.contain && x.state !== 'reported') || can.set_verifier || can.concession || can.residual || can.dismiss || can.recur ? <Section title="Other actions"><div className="flex flex-wrap gap-2 px-4 py-3">
          {can.contain && x.state !== 'reported' ? contain : null}
          {can.set_verifier ? <Action size="sm" label="Name another verifier" operation="defect.set_verifier" base={base} fields={[pick('verifier_id', 'Verifier', d.checkers.filter((c) => c.value !== can.me), { required: true }), note('Reason', true, 'reason')]} /> : null}
          {can.concession ? <Action size="sm" label="Request a concession" operation="defect.request_concession" base={base} description="Use it only when the defect will stay. The technical and financial authorities both decide." fields={[note('What stays, why, and under which limits'), upload(pid, 'document_id', 'Technical justification', 'FILE.A56', { required: true })]} /> : null}
          {can.residual ? <Action size="sm" label="Record an agreed open item" operation="defect.agree_residual" base={base} description="The client agreed in writing that this can stay open at handover. The defect itself stays open." fields={[note('What was agreed'), upload(pid, 'document_id', 'Signed agreement', 'FILE.A62', { required: true })]} /> : null}
          {can.dismiss ? <Action size="sm" label="No defect" operation="defect.dismiss" base={base} fields={[note('Why this is not a defect')]} /> : null}
          {can.recur ? <ReportDefect size="sm" projectId={pid} choices={choices} base={{ recurrence_of: x.id }} label="It happened again" /> : null}
        </div></Section> : null}
        {x.containment ? <Section title="Scope and cause"><Facts items={[['Contained by', x.containment], ['Also affected', x.extent], ['Cause', x.cause ?? 'Not known yet'], ['Kind of cause', x.cause_class ? CAUSES[x.cause_class] : null], ['Effect on time', x.schedule_effect], ['Cost', x.commercial_event ? 'May change cost or be a claim' : null], ['Led by', x.lead], ['Verifier', x.verifier]]} /></Section> : null}
        {d.corrections.length ? <Section title="Corrections" count={d.corrections.length}>{d.corrections.map((c) => (
          <Expandable key={c.id} startOpen={c.state !== 'accepted' && c.state !== 'failed'} summary={<span className="flex flex-wrap items-center gap-2 text-sm"><span className="num font-semibold">Round {c.round}</span><span>{FIXES[c.disposition]}</span>{c.state === 'accepted' ? <Badge tone="ok">Verified</Badge> : c.state === 'failed' ? <Badge tone="danger">Did not work</Badge> : <StateBadge kind="task" state={c.task_state} />}</span>}><div className="text-sm">
            <p className="whitespace-pre-wrap">{c.instructions}</p>
            <p className="text-muted">{c.owner} · {c.task_readable ? <Link className={LINK} href={`/tasks/${c.task_id}`}>{c.task_ref}</Link> : c.task_ref} · <span className="num">due {fmtDateTime(c.due_at)}</span></p>
            {c.note ? <p>{c.decided_by_name ? `${c.decided_by_name}: ` : ''}{c.note}</p> : null}{c.document ? <p><DocRef doc={c.document} files /></p> : null}
          </div></Expandable>
        ))}</Section> : null}
        {d.retest && checks.has(d.retest.id) ? <Section title="Retest"><InspectionRow x={d.retest} /></Section> : null}
        {x.closed_at ? <Section title="Closure"><Facts items={[['Closed', `${x.closed_by_name}, ${fmtDateTime(x.closed_at)}`], ['Note', x.close_note], ['To prevent it', x.preventive]]} /></Section> : null}
      </Split>
    </>
  );
}
