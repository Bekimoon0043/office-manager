import { fmtDate, fmtNumber } from '@/lib/format';
import type { ProjectChoices } from '@/lib/data';
import { MEASURES, opts, RELATIONS, type Activity, type EngineeringFile } from '@/lib/engineering';
import { Action, type FieldSpec } from '@/components/action';
import { Badge, Empty, Row, Section, StateBadge } from '@/components/ui/display';
import { Blockers, DocRef, note, packageField, packageOptions, pick, text, upload } from './shared';

export function ProgrammeView({ e, choices }: { e: EngineeringFile; choices: ProjectChoices }) {
  const { can, project: p } = e;
  const items = e.activities ?? [];
  const fields = (a?: Activity): FieldSpec[] => [
    packageField(packageOptions(e.packages), a?.package_id, true), text('code', 'Code', a?.code, { required: true }), text('name', 'Activity', a?.name, { required: true }),
    { name: 'owner_id', label: 'Who is responsible', type: 'person', required: true, defaultValue: a?.owner_id ?? '' }, text('quantity', 'Quantity', a?.quantity, { type: 'number', required: true }), text('unit', 'Unit', a?.unit, { required: true }),
    text('planned_start', 'Planned start', a?.planned_start, { type: 'date', required: true }), text('duration_days', 'Duration (days)', a?.duration_days, { type: 'number', required: true }),
    text('weight', 'Weight in its package (%)', a?.weight, { type: 'number', help: 'Only when the package is measured by its activities.' }), text('location', 'Place', a?.location), text('resources', 'People and equipment', a?.resources, { type: 'textarea' }), text('evidence_needed', 'Evidence of completion', a?.evidence_needed, { type: 'textarea' }),
  ];
  return (
    <>
      <Section title="How packages are measured" className="mb-5">
        {e.packages.map((w) => (
          <Row key={w.id} className="flex flex-wrap items-center gap-3">
            <div className="min-w-0 flex-1"><p className="font-semibold"><span className="num">{w.code}</span> {w.name}</p><p className="text-muted">{MEASURES[w.progress_source]} · <span className="num">{w.measurement === 'quantity' ? `${fmtNumber(w.accepted_quantity)} of ${fmtNumber(w.baseline_quantity)} ${w.unit ?? ''} accepted` : `${fmtNumber((w.fraction ?? 0) * 100, 1)}% accepted`}</span></p></div>
            {can.manager && !(w.fraction && w.fraction > 0) ? <Action label="Change" size="sm" operation="package.measure" base={{ package_id: w.id }} title={`How ${w.code} is measured`} description="Fixed once work has been accepted, so nothing is counted twice." fields={[pick('progress_source', 'Progress counts from', opts(MEASURES), { required: true, defaultValue: w.progress_source })]} /> : null}
          </Row>
        ))}
      </Section>
      <Section title="Activities" count={items.length} action={can.manager ? <Action label="Add an activity" size="sm" operation="activity.save" fields={fields()} description="Its dates must fall inside the approved dates of the package." /> : null}>
        {items.length ? items.map((a) => {
          const late = a.forecast_finish > a.planned_finish && a.state !== 'complete' && a.state !== 'cancelled';
          const live = a.state === 'planned' || a.state === 'active';
          const mine = a.owner_id === can.me || can.manager;
          const waiting = a.entries.filter((x) => x.state === 'reported');
          return (
            <div key={a.id} id={a.id} className="scroll-mt-20 border-b border-rule py-3 text-sm">
              <div className="px-4">
                <div className="flex flex-wrap items-center gap-2"><span className="num text-muted">{a.package} · {a.code}</span><StateBadge kind="activity" state={a.state} />{late ? <Badge tone="danger">Late</Badge> : null}{waiting.length ? <Badge tone="warn">Quantity to accept</Badge> : null}</div>
                <p className="mt-1 font-semibold">{a.name}</p>
                <p className="num mt-1 text-muted">Plan {fmtDate(a.planned_start)} to {fmtDate(a.planned_finish)}{a.forecast_start !== a.planned_start || a.forecast_finish !== a.planned_finish ? <span className={late ? 'font-semibold text-danger' : ''}> · now expected {fmtDate(a.forecast_start)} to {fmtDate(a.forecast_finish)}</span> : null}{a.actual_start ? ` · started ${fmtDate(a.actual_start)}` : ''}{a.actual_finish ? ` · finished ${fmtDate(a.actual_finish)}` : ''}</p>
                <p className="num text-muted">{fmtNumber(a.accepted_quantity)} of {fmtNumber(a.quantity)} {a.unit} accepted{a.weight !== null ? ` · ${fmtNumber(a.weight)}% of its package` : ''} · {a.owner_name}{a.location ? ` · ${a.location}` : ''}</p>
                {a.evidence_needed ? <p>Evidence: {a.evidence_needed}</p> : null}
              </div>
              {a.blockers.length ? <div className="mx-4 mt-2 overflow-hidden rounded-sm border border-rule bg-ground [&_li:last-child]:border-b-0"><Blockers items={a.blockers} /></div> : null}
              {a.links.length ? (
                <ul className="px-4 pt-1">{a.links.map((l) => (
                  <li key={l.id} className="flex flex-wrap items-center gap-2 py-1"><span className="min-w-0 flex-1">{RELATIONS[l.relation]}: <span className="num">{l.code}</span> {l.name}{l.lag_days ? <span className="num"> + {l.lag_days} days</span> : null}{l.kind === 'advisory' ? <span className="text-muted"> (advice only)</span> : null}</span>
                    {can.manager && live ? <Action label="Remove link" size="sm" variant="quiet" operation="activity.unlink" base={{ link_id: l.id }} fields={[note('Reason', true, 'reason')]} /> : null}</li>
                ))}</ul>
              ) : null}
              {a.entries.length ? (
                <ul className="mx-4 mt-2 border-t border-rule">{a.entries.map((x) => (
                  <li key={x.id} className="border-b border-rule py-2">
                    <div className="flex flex-wrap items-center gap-2"><StateBadge kind="progress_entry" state={x.state} /><span className="num">{fmtDate(x.work_date)}: {fmtNumber(x.quantity_reported)} {a.unit} reported{x.state === 'accepted' ? `, ${fmtNumber(x.quantity_accepted)} accepted` : ''}</span><span className="text-muted">{x.reported_by_name}{x.location ? ` · ${x.location}` : ''}</span></div>
                    {x.note ? <p>{x.note}</p> : null}{x.document ? <p><DocRef doc={x.document} files /></p> : null}
                    {x.decision_note ? <p className="text-muted">{x.decided_by_name}: {x.decision_note}</p> : null}
                    {x.state === 'reported' && can.manager && x.reported_by !== can.me ? (
                      <div className="mt-2 flex flex-wrap gap-2">
                        <Action label="Accept" size="sm" variant="primary" operation="progress.decide" base={{ entry_id: x.id, outcome: 'accept' }} fields={[text('quantity_accepted', `Accepted quantity (${a.unit})`, x.quantity_reported, { type: 'number', required: true }), note('Note', false, 'note', 'Needed when you accept less than was reported.')]} />
                        <Action label="Return" size="sm" operation="progress.decide" base={{ entry_id: x.id, outcome: 'return' }} fields={[note('What must be corrected')]} />
                      </div>
                    ) : null}
                  </li>
                ))}</ul>
              ) : null}
              {a.delays.length ? (
                <details className="px-4"><summary className="flex min-h-11 cursor-pointer items-center font-semibold text-brand">Forecast changes ({a.delays.length})</summary>
                  <ul className="border-t border-rule">{a.delays.map((y) => <li key={y.id} className="border-b border-rule py-2"><span className="num font-semibold">{y.ref}: {fmtDate(y.prior_finish)} → {fmtDate(y.forecast_finish)}</span> {y.notice_possible ? <Badge tone="gold">Notice may be due</Badge> : null}<span className="block">{y.reason}</span><span className="num block text-muted">First felt {fmtDate(y.first_impact_on)} · {y.owner_name}{y.recovery_action ? ` · recovery: ${y.recovery_action}` : ''}</span></li>)}</ul>
                </details>
              ) : null}
              {live ? (
                <div className="flex flex-wrap gap-2 px-4 pt-2 empty:hidden">
                  {a.state === 'planned' && mine && !a.blockers.length ? <Action label="Start" size="sm" variant="primary" operation="activity.start" base={{ activity_id: a.id }} confirm={`Record that ${a.code} ${a.name} started today.`} /> : null}
                  {a.state === 'active' && can.member ? <Action label="Report a quantity" size="sm" operation="progress.report" base={{ activity_id: a.id }} description="Enter only what was done since the last report." fields={[text('quantity', `Quantity (${a.unit})`, '', { type: 'number', required: true }), text('work_date', 'Work date', e.today, { type: 'date', required: true }), text('location', 'Place', a.location), upload(p.id, 'document_id', 'Photo or measurement', 'FILE.A50'), note('Note', false)]} /> : null}
                  {mine ? <Action label="Change the forecast" size="sm" operation="activity.forecast" base={{ activity_id: a.id }} description="The approved plan stays as it is. Later activities move with the forecast." fields={[
                    text('new_date', a.state === 'planned' ? 'New expected start' : 'New expected finish', a.state === 'planned' ? a.forecast_start : a.forecast_finish, { type: 'date', required: true }), note('Reason', true, 'reason'), text('first_impact_on', 'When it was first felt', e.today, { type: 'date', required: true }),
                    { name: 'notice_possible', label: 'The client may have to be given notice', type: 'checkbox' }, text('recovery_action', 'How the time can be recovered', '', { type: 'textarea' }), { name: 'recovery_cost', label: 'Recovery costs money', type: 'checkbox' }, { name: 'owner_id', label: 'Who recovers it', type: 'person', defaultValue: a.owner_id }, upload(p.id, 'document_id', 'Supporting record', 'FILE.A52'),
                  ]} /> : null}
                  {can.manager ? <>
                    <Action label="Add a link" size="sm" operation="activity.link" base={{ activity_id: a.id }} title={`What ${a.code} depends on`} fields={[pick('predecessor_id', 'Earlier activity', choices.activities.filter((x) => x.value !== a.id), { required: true }), pick('relation', 'Relation', opts(RELATIONS), { required: true, defaultValue: 'FS' }), text('lag_days', 'Days between', 0, { type: 'number' }), pick('kind', 'Strength', [{ value: 'hard', label: 'It blocks the start' }, { value: 'advisory', label: 'Advice only' }], { required: true, defaultValue: 'hard' })]} />
                    {a.state === 'planned' && ['pursuit', 'submitted', 'awarded', 'mobilizing'].includes(p.stage) ? <Action label="Edit" size="sm" operation="activity.save" base={{ activity_id: a.id }} fields={fields(a)} /> : null}
                    {!(a.accepted_quantity > 0) ? <Action label="Cancel" size="sm" variant="quiet" operation="activity.cancel" base={{ activity_id: a.id }} title={`Cancel ${a.code}`} submitLabel="Cancel this activity" fields={[note('Reason', true, 'reason')]} /> : null}
                  </> : null}
                </div>
              ) : null}
            </div>
          );
        }) : <Empty>No activity is planned yet.</Empty>}
      </Section>
    </>
  );
}
