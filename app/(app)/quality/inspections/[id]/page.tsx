import Link from 'next/link';
import { notFound } from 'next/navigation';
import { readableIds } from '@/lib/data';
import { fmtDateTime, fmtNumber, fmtDate, toLocalInput } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { ENVIRONMENTS, opts, resultOf, type InspectionDetail } from '@/lib/engineering';
import { RecordStep } from '@/components/engineering/record';
import { Action, type FieldSpec } from '@/components/action';
import { History } from '@/components/decision';
import { Blockers, checkLine, DefectRow, DocRef, Impacts, InspectionRow, LINK, note, pick, text, upload } from '@/components/engineering/shared';
import { ProjectLink } from '@/components/project-link';
import { Facts, Notice, PageHeader, Row, Section, Split, StateBadge } from '@/components/ui/display';

export const metadata = { title: 'Inspection' };

export default async function InspectionPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = /^[0-9a-f-]{36}$/i.test(id) ? await read<InspectionDetail | null>('get_inspection', { p_id: id }) : null;
  if (!d) notFound();
  const { inspection: i, check: q, can } = d;
  const base = { inspection_id: i.id };
  // a named reviewer from outside the project sees this inspection, not the rest of the project
  const [inProject, others, faults] = await Promise.all([readableIds('projects', [d.project.id]), readableIds('inspections', d.attempts.map((x) => x.id)), readableIds('defects', d.defects.map((x) => x.id))]);
  const attempts = d.attempts.filter((x) => others.has(x.id)), defects = d.defects.filter((x) => faults.has(x.id)), member = inProject.has(d.project.id);
  const live = ['requested', 'scheduled', 'pending'].includes(i.state);
  const units = i.quantity !== null && i.points.length === 0;
  const past = new Date(i.planned_at).getTime() < Date.now();
  const next = i.state === 'pending' ? 'The observation is recorded. The reviewer decides the result.' : i.state === 'requested' ? (past ? 'The planned time has passed. Record what happened.' : 'The reviewer confirms the visit.') : i.state === 'scheduled' ? (past ? 'The planned time has passed. Record what happened.' : `The visit is planned for ${fmtDateTime(i.planned_at)}.`)
    : i.state === 'cancelled' ? 'This visit was cancelled. Nothing was released.' : i.result === 'accepted' ? 'Accepted for exactly the scope below.' : i.result === 'not_performed' ? 'Nothing was tested. Request a new visit.' : 'The failed scope stays on hold until it is corrected and tested again.';
  const mine = Boolean(live && can.decide);
  const blocked = i.state === 'pending' ? d.blockers.length : 0;
  const command = !mine ? next : i.state === 'pending' ? 'Decide the result.' : past ? 'The planned time has passed. Record what happened.' : i.state === 'requested' ? 'Confirm the visit.' : next;
  const record: FieldSpec[] = [
    note('What was seen, including anything unusual', true, 'observations'), pick('environment', 'Where it was done', opts(ENVIRONMENTS), { required: true, defaultValue: i.environment ?? q.environment }), text('performed_at', 'Done at', i.performed_at ? toLocalInput(i.performed_at) : '', { type: 'datetime', help: 'Leave empty for now.' }), text('personnel', 'Who took part', i.personnel),
    ...(q.witness_party ? [pick('witness_attended', `Did ${q.witness_party} attend?`, [{ value: 'true', label: 'Yes' }, { value: 'false', label: 'No' }], { required: true, defaultValue: i.witness_attended === null ? '' : String(i.witness_attended) }), text('witness_name', 'Name of the witness', i.witness_name)] : []),
    ...(q.unit ? [text('measured', `Measured value (${q.unit})`, i.measured, { required: true })] : [text('measured', 'Measured values', i.measured)]),
    ...(q.needs_instrument ? [text('instrument_ref', 'Instrument', i.instrument_ref), text('calibration_until', 'Calibration valid until', i.calibration_until, { type: 'date' }), upload(d.project.id, 'calibration_document_id', 'Calibration certificate', 'FILE.A55')] : []),
    ...(q.sampling_plan ? [text('sample_size', 'Number of samples', i.sample_size, { type: 'number' }), text('sample_ids', 'Which samples', i.sample_ids)] : []),
    ...(q.stage === 'test' ? [text('build_version', 'Software or settings version', i.build_version)] : []),
    text('conditions', 'Conditions', i.conditions, { help: 'For example weather, load or temperature.' }), text('departures', 'Differences from the approved method', i.departures, { type: 'textarea' }), upload(d.project.id, 'document_id', 'Record or photos', q.stage === 'test' ? 'FILE.A57' : 'FILE.A55', { help: i.document ? `Leave empty to keep ${i.document.ref}.` : undefined }),
  ];
  if (i.observations) record[0].defaultValue = i.observations;
  return (
    <>
      <div>
        <PageHeader back={{ href: '/quality', label: 'Quality' }} kicker={<><span className="num">{i.ref}</span> · {checkLine(q)}{i.attempt > 1 ? ` · attempt ${i.attempt}` : ''}</>} title={i.check} state={<StateBadge kind="inspection" state={resultOf(i)} />} />
        {i.environment === 'simulation' && q.environment === 'field' ? <Notice tone="warn" title="This was a simulation">It cannot stand in for the test on site.</Notice> : null}
      </div>
      <RecordStep text={command} holder={live ? i.reviewer : null} idle={!live && !can.retest} mine={mine} ring={mine}>
        {mine && blocked ? <p className="w-full text-sm">{blocked} {blocked === 1 ? 'thing stands' : 'things stand'} against acceptance. <a href="#before" className="font-semibold underline underline-offset-4">Read {blocked === 1 ? 'it' : 'them'} first</a></p> : null}
        {can.schedule ? <Action label={i.state === 'requested' ? 'Confirm the visit' : 'Change the visit'} variant={can.decide && !past ? 'primary' : 'secondary'} operation="inspection.schedule" base={base} fields={[text('planned_at', 'Visit', toLocalInput(i.planned_at), { type: 'datetime', required: true }), ...(can.manager ? [pick('reviewer_id', 'Reviewer', d.checkers, { defaultValue: i.reviewer_id })] : []), ...(q.witness_party ? [note(`Notice given to ${q.witness_party}`, false, 'notice_evidence')] : [])]} /> : null}
        {can.record ? <Action label={i.state === 'pending' ? 'Correct the observation' : 'Record what was seen'} variant={i.state !== 'pending' && past ? 'primary' : 'secondary'} operation="inspection.record" base={base} description="Record the facts. The reviewer decides the result separately." fields={record} /> : null}
        {can.decide ? <Action label="Decide the result" variant={i.state === 'pending' ? 'primary' : 'secondary'} operation="inspection.decide" base={base} description="A failed or partial result opens a defect for the exact scope that failed." fields={[
          pick('result', 'Result', [...(i.state === 'pending' ? [{ value: 'accepted', label: 'Accepted' }, ...(units || i.points.length > 1 ? [{ value: 'partial', label: 'Partly accepted' }] : []), { value: 'failed', label: 'Failed' }] : []), { value: 'not_performed', label: 'Not performed' }], { required: true }),
          ...(units && i.state === 'pending' ? [text('accepted_quantity', `Accepted (${i.unit})`, i.quantity, { type: 'number' }), text('held_quantity', 'Held for correction', 0, { type: 'number' }), text('rejected_quantity', 'Rejected', 0, { type: 'number' })] : []),
          ...(i.points.length > 1 && i.state === 'pending' ? [{ name: 'failed_point_ids', label: 'Positions that failed', type: 'multiselect', options: i.points, help: 'Only when the result is partly accepted.' } as FieldSpec] : []), note('Reason or note', false, 'note', 'Needed for anything other than accepted.'),
        ]} /> : null}
        {can.retest ? <Action label="Request the retest" variant="primary" operation="inspection.request" base={{ retest_of_id: i.id }} redirectTo="/quality/inspections/{inspection_id}" fields={[text('planned_at', 'Planned visit', '', { type: 'datetime', required: true }), ...(i.lot_id && units ? [text('quantity', `Quantity presented (${i.unit})`, i.held_quantity || i.quantity, { type: 'number', required: true })] : []), ...(q.witness_party ? [note(`How ${q.witness_party} was given notice`, true, 'notice_evidence')] : [])]} /> : null}
        {can.cancel ? <Action label="Cancel the visit" operation="inspection.cancel" base={base} fields={[note('Reason', true, 'reason')]} submitLabel="Cancel this visit" /> : null}
      </RecordStep>
      <Split side={<>
        <Section title="History" count={d.history.length}><History events={d.history} /></Section>
      </>}>
        {i.state === 'pending' && d.blockers.length ? <Section id="before" title="Before it can be accepted"><Blockers items={d.blockers} /></Section> : null}
        {i.decided_at ? <Section title="Result">
          <Facts items={[['Decided', `${i.decided_by_name}, ${fmtDateTime(i.decided_at)}`], units && i.accepted_quantity !== null ? ['Quantities', `${fmtNumber(i.accepted_quantity)} accepted, ${fmtNumber(i.held_quantity ?? 0)} held, ${fmtNumber(i.rejected_quantity ?? 0)} rejected of ${fmtNumber(i.quantity)} ${i.unit}`] : null, i.points.length && i.result !== 'not_performed' ? ['Accepted', i.points.filter((n) => n.accepted).map((n) => n.label).join(', ') || 'None'] : null, i.points.some((n) => !n.accepted) && i.result ? ['Not accepted', i.points.filter((n) => !n.accepted).map((n) => n.label).join(', ')] : null]} />
          {i.decision_note ? <p className="px-4 py-3 text-sm whitespace-pre-wrap">{i.decision_note}</p> : null}
        </Section> : null}
        {defects.length ? <Section title="Defects from this result" count={defects.length}>{defects.map((x) => <DefectRow key={x.id} x={x} />)}</Section> : null}
        {d.impacts.length ? <Section title="Effects of changes"><Impacts items={d.impacts} can={can} /></Section> : null}
        <Section title="What is inspected">
          <Facts items={[
            ['Project', <ProjectLink key="p" project={d.project} />], ['Scope', i.points[0] && member ? <Link key="f" className={LINK} href={`/engineering/fronts/${i.points[0].front_id}#points`}>{i.where}</Link> : i.lot_id && member ? <Link key="l" className={LINK} href={`/engineering/lots/${i.lot_id}`}>{i.where}</Link> : i.where], i.quantity !== null && units ? ['Presented', `${fmtNumber(i.quantity)} ${i.unit}`] : null, ['Accepted when', q.criterion + (q.unit ? ` (${q.unit})` : '')],
            ['Method', q.method ? <DocRef key="m" doc={q.method} /> : null], ['Requirement', q.requirement], ['Reviewer', i.reviewer], ['Holds', q.successor], ['Requested by', `${i.requested_by_name}, ${fmtDateTime(i.requested_at)}`], ['Notice', i.notice_evidence], ['Sampling', q.sampling_plan], ['If the witness is absent', q.witness_absence_rule],
          ]} />
        </Section>
        {i.observations ? <Section title="Observation">
          <Row className="whitespace-pre-wrap">{i.observations}</Row>
          <Facts items={[['Done', `${fmtDateTime(i.performed_at)}, recorded by ${i.performed_by_name}`], ['Where', i.environment ? ENVIRONMENTS[i.environment] : null], ['Measured', i.measured ? `${i.measured} ${q.unit ?? ''}` : null], ['Took part', i.personnel], q.witness_party ? ['Witness', i.witness_attended ? `${i.witness_name ?? q.witness_party} attended` : `${q.witness_party} did not attend`] : null, ['Instrument', i.instrument_ref ? `${i.instrument_ref}${i.calibration_until ? `, calibrated until ${fmtDate(i.calibration_until)}` : ''}` : null], ['Calibration', i.calibration ? <DocRef key="c" doc={i.calibration} files /> : null], ['Samples', [i.sample_size, i.sample_ids].filter(Boolean).join(': ')], ['Version', i.build_version], ['Conditions', i.conditions], ['Departures', i.departures], ['Record', i.document ? <DocRef key="d" doc={i.document} files /> : null]]} />
        </Section> : null}
        {attempts.length ? <Section title="Other attempts of this check" count={attempts.length}>{attempts.map((x) => <InspectionRow key={x.id} x={x} />)}</Section> : null}
      </Split>
    </>
  );
}
