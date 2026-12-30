import { fmtDate, fmtDateTime } from '@/lib/format';
import { choose } from '@/lib/stock';
import { PARTS, SHOWS, type Release } from '@/lib/rollout';
import { Action } from '@/components/action';
import { check, moment, person } from '@/components/contracts/shared';
import { DocRef, note, pick, text } from '@/components/engineering/shared';
import { day, number } from '@/components/stock/shared';
import { count, minutes, proof } from './parts';
import { Badge, Empty, Notice, Row, Section, StateBadge, StatTiles } from '@/components/ui/display';

export function Training({ d }: { d: Release }) {
  const { can } = d, base = { release_id: d.release.id }, groups = Object.entries(PARTS).map(([part, label]) => ({ part, label, rows: d.trainees.filter((t) => t.part === part) })).filter((g) => g.rows.length);
  const all = d.trainees.length, passed = d.trainees.filter((t) => t.results[0]?.passed).length;
  return (
    <>
      <Notice tone="info" title="Learning is not measured as performance">Results here only show who can start. They never enter a performance review.</Notice>
      <div className="mb-5 flex flex-wrap items-center justify-between gap-3"><p className="text-sm"><span className="num font-semibold">{passed} of {all}</span> passed an exercise without help</p>{can.edit ? <Action label="Add a person" variant="primary" operation="rollout.trainee" base={base} description="List the owner and the backup of every kind of work." fields={[person('person_id', 'Person'), pick('part', 'Kind of work', choose(PARTS), { required: true }), check('is_backup', 'As the backup')]} /> : null}</div>
      {groups.length ? groups.map((g) => <Section key={g.part} title={g.label} count={g.rows.length} className="mb-5">{g.rows.map((t) => { const x = t.results[0]; return <Row key={t.id}>
        <div className="flex flex-wrap items-start justify-between gap-3"><p className="text-base font-semibold">{t.person}{t.is_backup ? <span className="font-normal text-muted"> (backup)</span> : null}</p><Badge tone={x ? (x.passed ? 'ok' : 'warn') : 'neutral'}>{x ? (x.passed ? 'Can work alone' : 'Trains again') : 'Not trained'}</Badge></div>
        {t.results.map((y, i) => <p key={i} className={i ? 'text-muted' : ''}><span className="num">{fmtDate(y.on)}</span>: {y.exercise}, {y.passed ? 'done without help' : 'not yet'}. {y.gaps ? `Still to learn: ${y.gaps}. ` : ''}{y.retrain_on ? <>Again on <span className="num">{fmtDate(y.retrain_on)}</span>. </> : null}<span className="text-muted">Seen by {y.observer}, {y.build}</span></p>)}
        <div className="mt-2 flex flex-wrap gap-2 empty:hidden">{can.train && !t.mine && (d.team || can.lead) ? <Action label="Record an exercise" size="sm" operation="rollout.train" base={{ ...base, trainee_id: t.id }} title={t.person} description="Show it once with explanations. Then the person does a second example alone. Attendance is no proof." fields={[day('held_on', 'Date', '', { required: true }), text('exercise', 'Second example', '', { required: true }), pick('passed', 'Result', [{ value: 'true', label: 'Done alone and correct' }, { value: 'false', label: 'Not yet' }], { required: true }), check('unaided', 'Nobody helped', { showIf: { field: 'passed', equals: 'true' } }), { ...note('What is still to learn', true, 'gaps'), showIf: { field: 'passed', equals: 'false' } }, day('retrain_on', 'Trains again on', '', { required: true, showIf: { field: 'passed', equals: 'false' } })]} /> : null}
          {can.edit ? <Action label="Remove" size="sm" variant="quiet" operation="rollout.untrain" base={{ ...base, trainee_id: t.id }} fields={[note('Reason', true, 'reason')]} /> : null}</div>
      </Row>; })}</Section>) : <Section className="mb-5"><Empty>{can.lead ? 'Nobody is listed yet. Add every owner, every backup and one person of each kind of work.' : 'You are not on the training list of this release.'}</Empty></Section>}
    </>
  );
}

export function Trial({ d }: { d: Release }) {
  const { release: r, can, trial: t, limits } = d, base = { release_id: r.id };
  return (
    <>
      <StatTiles items={[{ label: 'Working days in a row', value: <>{t.days} of {t.need}</>, tone: t.days >= t.need ? 'ok' : undefined }, { label: 'Days off compared', value: t.off_days, tone: t.off_days ? 'ok' : undefined }, { label: 'Open differences', value: t.open, tone: t.open ? 'danger' : undefined }, { label: 'Shown in practice', value: <>{t.shows.length} of {Object.keys(SHOWS).length}</>, note: Object.entries(SHOWS).filter(([k]) => !t.shows.includes(k)).map(([, v]) => v).join('. ') || undefined }]} />
      <Section title="Daily comparison" count={d.days.length} className="mb-5" action={can.day ? <Action label="Compare a day" size="sm" variant="primary" operation="rollout.day" base={base} description="Compare the earlier record with this platform at the end of the day. Bank payments, orders and client letters stay out of the trial." fields={[day('on_date', 'Day', '', { required: true }), note('What was compared', true, 'compared', 'Case numbers, counts, amounts, quantities, decisions and deadlines.'), note('Difference, if there is one', false, 'difference'), text('source', 'Which entry explains it', '', { help: 'Needed with a difference.' }), person('owner_id', 'Who explains it', '', { required: false, help: 'Needed with a difference.' }), { name: 'shows', label: 'This day also showed', type: 'multiselect', options: choose(SHOWS) }]} /> : null}>
        {d.days.length ? d.days.map((x) => <Row key={x.id} emphasis={x.can_explain}><div className="flex flex-wrap items-start justify-between gap-3"><p><span className="num font-semibold">{fmtDate(x.on)}</span>{x.working ? '' : ' (day off)'}: {x.compared}</p><Badge tone={!x.difference ? 'ok' : x.resolution ? 'neutral' : 'danger'}>{!x.difference ? 'Equal' : x.resolution ? 'Explained' : 'Difference'}</Badge></div>
          {x.difference ? <p>{x.difference}. <span className="text-muted">From {x.source}. {x.resolution ? '' : `With ${x.owner}.`}</span></p> : null}{x.resolution ? <p>{x.resolution} <span className="text-muted">{x.resolved_by}</span></p> : null}<p className="text-muted">{x.shows.length ? `Shown: ${x.shows.map((s) => SHOWS[s]).join(', ')}. ` : ''}{x.by}</p>
          {x.can_explain ? <div className="mt-2"><Action label="Explain it" size="sm" variant="primary" operation="rollout.explain" base={{ ...base, day_id: x.id }} fields={[note('Cause and what was corrected', true, 'resolution')]} /></div> : null}</Row>) : <Empty>No day was compared yet.</Empty>}
      </Section>
      <Section title="Recovery rehearsals" count={d.recoveries.length} action={can.recovery ? <Action label="Record a rehearsal" size="sm" operation="rollout.recovery" base={base} title="Recovery rehearsal" description="Restore into a separate place. Never over the platform people work in." fields={[moment('incident_at', 'The interruption began'), moment('point_at', 'The restored records end at'), moment('restored_at', 'Work was possible again at'), number('fallback_minutes', 'Measured minutes to return to the earlier way'), note('What was restored', true, 'manifest', 'Database, files, keys, settings and versions.'), note('What was compared with the bank, suppliers and offices', true, 'external'), note('What is still unresolved', false, 'unresolved'), proof(), person('confirmer_id', 'Who confirms that the records are usable', '', { help: 'A person who owns the work, not yourself.' })]} /> : null}>
        {d.recoveries.length ? d.recoveries.map((x) => <Row key={x.id} emphasis={x.can_confirm}><div className="flex flex-wrap items-start justify-between gap-3"><p className="num font-semibold">{fmtDateTime(x.incident_at)}</p><StateBadge kind="ro_check" state={x.state === 'open' ? 'done' : x.state} /></div>
          <p>Lost work <span className={x.lost > limits.lost ? 'num font-semibold text-danger' : 'num font-semibold'}>{minutes(x.lost)}</span> of at most {minutes(limits.lost)}. Down for <span className={x.down > limits.down ? 'num font-semibold text-danger' : 'num font-semibold'}>{minutes(x.down)}</span> of at most {minutes(limits.down)}. Return to the earlier way {minutes(x.fallback)}.</p>
          <p>{x.manifest}. {x.external}. <DocRef doc={x.document} /></p>{x.unresolved ? <p className="font-semibold text-danger">Unresolved: {x.unresolved}</p> : null}<p className="text-muted">{x.by}. {x.state === 'open' ? `With ${x.confirmer}` : `${x.confirmer}: ${x.note}`}</p>
          {x.can_confirm ? <div className="mt-2 flex flex-wrap gap-2"><Action label="Confirm" size="sm" variant="primary" operation="rollout.confirm" base={{ ...base, recovery_id: x.id, accept: true }} disabledReason={x.unresolved ? 'Something is still unresolved.' : null} fields={[note('Which records you opened and compared')]} /><Action label="Send back" size="sm" operation="rollout.confirm" base={{ ...base, recovery_id: x.id, accept: false }} fields={[note('What is missing')]} /></div> : null}</Row>) : <Empty>No rehearsal was recorded. The latest safe decision time depends on it.</Empty>}
      </Section>
      <p className="mt-3 text-sm text-muted">{count(t.need, 'working day')} in a row, one day off, no open difference.</p>
    </>
  );
}
