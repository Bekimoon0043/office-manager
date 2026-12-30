import Link from 'next/link';
import type { Option } from '@/components/action';
import { fmtDate, fmtDateTime, fmtMoney, fmtNumber } from '@/lib/format';
import type { WorkOrder, WorkUnit, WorkshopChoices } from '@/lib/growth/types';
import { RESULT, options } from '@/lib/growth/words';
import { Buttons, Decision, Do, file, isOpen, lines, many, rows } from '@/components/growth/shared';
import { check, moment, person } from '@/components/contracts/shared';
import { DocRef, LINK, note, pick, text } from '@/components/engineering/shared';
import { day, number, qty } from '@/components/stock/shared';
import { Badge, Empty, Row, Section, StateBadge } from '@/components/ui/display';

type P = { o: WorkOrder; c: WorkshopChoices | null };
const unitName = (u: WorkUnit) => u.serial ?? `Unit ${u.no}`;
const unitOptions = (o: WorkOrder, keep: (u: WorkUnit) => boolean): Option[] => o.units.filter(keep).map((u) => ({ value: u.id, label: unitName(u) }));
const YES = [{ value: 'accept', label: 'It is right' }, { value: 'return', label: 'It is not right' }];
const USE_KIND: Record<string, string> = { output: 'in the units', offcut: 'offcuts kept', uncut: 'returned uncut', loss: 'lost' };

/** What is needed, what was issued and what happened to it. */
export function MaterialView({ o, c }: P) {
  const { can } = o, base = { order_id: o.id }, inUnits = unitOptions(o, (u) => !['cancelled', 'lost'].includes(u.state)), n = (x: number) => fmtNumber(x, 4) || '0', cell = 'num px-3 py-2 text-right';
  return (
    <>
      <Section title="Material needed" count={o.needs.length} className="mb-5">{o.needs.length ? o.needs.map((x) => (
        <Row key={x.id} emphasis={Boolean(x.shortage)}>
          <div className="flex flex-wrap justify-between gap-2"><p className="font-semibold">{x.item}, <span className="num">{qty(x.asked, x.unit)}</span></p>{x.shortage ? <Badge tone="danger">Missing {Number(x.shortage.quantity) > 0 ? qty(x.shortage.quantity, x.unit) : `${x.shortage.pieces} pieces`}</Badge> : <Badge tone="ok">Covered</Badge>}</div>
          <p className="num text-muted">{[`${qty(x.net, x.unit)} in the units`, Number(x.gross) !== Number(x.net) ? `${n(x.gross)} with allowance` : null, x.cut_length ? `pieces of ${n(x.cut_length)}` : null, x.supply ? `${n(x.supply.free ?? 0)} free in the store, ${n(x.supply.due ?? 0)} arriving in time` : null].filter(Boolean).join(' · ')}</p>
          {x.asked_note ? <p>{x.asked_note}</p> : null}{x.shortage?.plan ? <p>{x.shortage.plan}</p> : null}{x.demand ? x.demand.open ? <Link className={LINK} href={`/stock/requests/${x.demand.id}`}>{x.demand.ref}</Link> : <span className="num text-muted">{x.demand.ref}</span> : null}
          {can.plan ? <Buttons><Do op="workshop.ask" size="sm" base={{ need_id: x.id }} label="Change the request" title={`Change the request for ${x.item}`} description="A larger amount than the definition needs a reason." fields={[number('quantity', `Quantity (${x.unit})`, x.asked), ...(x.alternatives.length ? [pick('alternative_id', 'Use an approved substitute', x.alternatives)] : []), note('Why', true, 'reason')]} />{x.shortage && c ? <Do op="workshop.buy" size="sm" base={{ ...base, shortage_id: x.shortage.id }} label="Link a purchase" title={`Purchase for ${x.item}`} fields={[pick('buy_request_id', 'Purchase request that was sent', c.buys, { required: true }), note('Plan until it arrives', false)]} /> : null}</Buttons> : null}
        </Row>)) : <Empty>No material is needed.</Empty>}</Section>
      <Section title="Issued to this order" count={o.issues.length} className="mb-5">{o.issues.length ? o.issues.map((x) => (
        <Row key={x.id} emphasis={x.mine && Number(x.left) > 0}>
          <div className="flex flex-wrap justify-between gap-2"><p className="font-semibold">{x.item} <Link className={LINK} href={`/workshop/trace?q=${encodeURIComponent(x.lot)}`}>{x.lot}</Link></p><Link className={`${LINK} num`} href={`/stock/issues/${x.id}`}>{x.ref}</Link></div>
          <p className="num text-muted">{qty(x.quantity, x.unit)} issued to {x.holder}, {n(x.left)} not yet explained</p>
          {x.mine && Number(x.left) > 0 && o.state === 'released' ? <Buttons>
            <Do op="workshop.use" kit="use" size="sm" variant="primary" base={{ issue_id: x.id }} label="Say what happened to it" title={`${x.item}, ${x.lot}`} description={`${qty(x.left, x.unit)} are with you. A reviewer or the store confirms.`} fields={[text('used', `In the units (${x.unit})`, '', { type: 'number' }), many('unit_ids', 'Units that contain it', inUnits), lines('offcuts', `Offcuts that can be used again (${x.unit})`, { help: 'The length of each piece, one on each line.' }), text('uncut', `Returned uncut (${x.unit})`, '', { type: 'number' }), text('loss', `Lost (${x.unit})`, '', { type: 'number', help: 'A loss needs a note.' }), note('Note', false), file('document_id', 'Evidence')]} />
            <Do op="workshop.difference" kit="difference" size="sm" base={{ issue_id: x.id }} label="Something is missing" title={`${x.item} that nobody can explain`} fields={[number('quantity', `Quantity (${x.unit})`), note('What was looked for')]} />
          </Buttons> : null}
        </Row>)) : <Empty>The store has not issued anything yet.</Empty>}</Section>
      {o.uses.length ? <Section title="Reported use" count={o.uses.length} className="mb-5">{o.uses.map((x) => <Row key={x.id} emphasis={x.can_accept}><div className="flex flex-wrap justify-between gap-2"><p className="font-semibold">{x.item} <span className="num text-muted">{x.issue}</span></p><Badge tone={x.state === 'accepted' ? 'ok' : x.state === 'reported' ? 'warn' : 'neutral'}>{x.state === 'accepted' ? 'Confirmed' : x.state === 'reported' ? 'To be confirmed' : 'Refused'}</Badge></div>
        <p className="num">{x.lines.map((l) => `${n(l.quantity)} ${USE_KIND[l.kind] ?? l.kind}${l.unit_no ? ` (unit ${l.unit_no})` : ''}`).join(', ')}</p>{x.can_accept ? <Buttons><Do op="issue.confirm" size="sm" variant="primary" base={{ closing_id: x.id }} label="Check" title="Check the reported use" fields={[pick('outcome', 'Result', YES, { required: true }), note('Note', false)]} /></Buttons> : null}</Row>)}</Section> : null}
      <Section title="Material balance" action={can.review && o.balance.length && !o.signed ? <Do op="workshop.sign" size="sm" variant="primary" base={base} label="Sign the balance" title="Sign the material balance" description="Every quantity must be explained. The person who held the material cannot sign." fields={[note('Note', false)]} /> : o.signed && o.balance.length ? <Badge tone="ok">Signed</Badge> : null}>
        {o.balance.length ? <div className="overflow-x-auto"><table className="w-full min-w-[42rem] text-sm"><thead><tr className="border-b border-rule text-muted"><th scope="col" className="px-4 py-2 text-left font-medium">Material</th>{['Issued', 'In units', 'Offcuts', 'Returned', 'Lost', 'Waiting', 'Not explained'].map((h) => <th key={h} scope="col" className="px-3 py-2 text-right font-medium">{h}</th>)}</tr></thead>
          <tbody>{o.balance.map((b) => <tr key={b.item_id} className="border-b border-rule last:border-b-0"><th scope="row" className="px-4 py-2 text-left font-normal">{b.item} <span className="text-muted">({b.unit})</span></th>{[b.issued, b.output, b.offcut, b.uncut, b.loss, b.waiting].map((v, i) => <td key={i} className={cell}>{n(v)}</td>)}<td className={`${cell} font-semibold ${Number(b.unexplained) ? 'text-danger' : 'text-ok'}`}>{n(b.unexplained)}</td></tr>)}</tbody></table></div> : <Empty>Nothing was issued, so there is nothing to balance.</Empty>}</Section>
    </>
  );
}

/** The operations with their people, bookings and recorded time. */
export function WorkView({ o, c }: P) {
  const { can } = o, base = { order_id: o.id }, making = o.units.filter((u) => u.state === 'making'), open = o.runs.filter((r) => r.state === 'recorded'), serial = o.units.length > 0;
  return (
    <>
      <Section title="Operations" count={o.steps.length} className="mb-5" action={can.work ? <Do op="workshop.finish" size="sm" base={base} label="Present finished units" title="Present finished units for inspection" description="A unit is not stock until its inspection is passed." fields={[rows('lines', 'Finished', making.length ? [{ name: 'unit_id', label: 'Unit', options: making.map((u) => ({ value: u.id, label: `Unit ${u.no}` })) }, { name: 'serial', label: 'Serial number', optional: true }] : [{ name: 'quantity', label: `Quantity (${o.unit})`, type: 'number' }, { name: 'serial', label: 'Lot number' }], { required: true, help: making.length ? 'Leave the serial number empty for units that are not finished.' : undefined, defaultRows: making.length ? making.map((u) => ({ unit_id: u.id, serial: u.serial ?? '' })) : [{}] })]} /> : null}>
        {o.steps.map((s) => (
          <Row key={s.id}>
            <div className="flex flex-wrap justify-between gap-2"><p className="font-semibold"><span className="num text-muted">{s.seq}.</span> {s.title} {s.hold_point ? <Badge tone={s.passed_at ? 'ok' : 'gold'}>{s.passed_at ? `Passed by ${s.passed_by_name}` : 'Hold point'}</Badge> : null}</p><span className="num">{fmtNumber(s.done) || '0'} of {fmtNumber(s.planned)}</span></div>
            <p className="text-muted">{[s.center, s.owner_name ? `done by ${s.owner_name}` : 'nobody is named', s.inspector_name ? `checked by ${s.inspector_name}` : null, `${fmtNumber(Number(s.setup) + Number(s.run) * Number(s.planned))} minutes planned`].filter(Boolean).join(' · ')}</p>{s.evidence ? <p>Evidence: {s.evidence}</p> : null}
            {s.bookings.map((b) => <p key={b.id} className="num mt-1 flex flex-wrap items-center gap-2">{fmtDateTime(b.starts_at)} to {fmtDateTime(b.ends_at).split(', ').pop()}, {fmtNumber(b.quantity)}, {b.person_name}, {b.center}{can.plan ? <Do op="workshop.book" size="sm" variant="quiet" base={{ booking_id: b.id }} label="Remove" confirm="Remove this booking?" /> : null}</p>)}
            <Buttons>
              {can.work && Number(s.done) < Number(s.planned) ? <Do op="workshop.run" size="sm" variant="primary" base={{ step_id: s.id, kind: 'work' }} label="Record work" title={s.title} fields={[...(serial ? [many('unit_ids', 'Units', unitOptions(o, (u) => ['planned', 'making'].includes(u.state) && !u.hold_reason), { required: true })] : [number('quantity', `Quantity (${o.unit})`)]), moment('started_at', 'Started'), moment('stopped_at', 'Stopped'), { ...person('performed_by', 'Who did it'), required: false, help: 'Leave empty when it was you.' }, text('equipment', 'Machine or tool'), text('machine_minutes', 'Machine minutes', '', { type: 'number' }), note('What was done'), text('problem', 'Problem'), file('document_id', s.evidence ?? 'Evidence', { required: Boolean(s.evidence) })]} /> : null}
              {s.hold_point && !s.passed_at && can.review ? <Do op="workshop.pass" size="sm" base={{ step_id: s.id }} label="Pass the hold point" title={`Pass: ${s.title}`} description="The next operation may start after this." fields={[note('What was checked'), file('document_id', 'Evidence')]} /> : null}
              {can.lead ? <Do op="workshop.assign" size="sm" base={{ step_id: s.id }} label="Name people" title={s.title} fields={[person('owner_id', 'Who does it', s.owner_id), pick('inspector_id', 'Who checks it', c?.reviewers ?? [], { defaultValue: s.inspector_id ?? '' })]} /> : null}
              {can.plan && c ? <Do op="workshop.book" size="sm" base={{ step_id: s.id }} label="Book time" title={`Book time for ${s.title}`} description="The booking takes the planned minutes. It must fit in the shift." fields={[moment('starts_at', 'From'), number('quantity', 'Quantity', Number(s.planned) - s.bookings.reduce((a, b) => a + Number(b.quantity), 0)), person('person_id', 'Who', s.owner_id), pick('center_id', 'Work center', c.centers, { defaultValue: s.center_id ?? '' })]} /> : null}
            </Buttons>
          </Row>))}</Section>
      <Section title="Recorded time" count={o.runs.length} action={can.lead && open.length ? <Do op="workshop.time" size="sm" variant="primary" base={base} label="Confirm time" title="Confirm working time" description="Only confirmed time counts for the cost. Nobody confirms their own." fields={[many('run_ids', 'Entries', open.map((r) => ({ value: r.id, label: `${r.step}, ${r.performed_by_name}, ${fmtDateTime(r.started_at)}` })), { required: true, defaultValue: open.map((r) => r.id) }), pick('outcome', 'Result', YES, { required: true }), note('Note', false)]} /> : null}>
        {o.runs.length ? o.runs.map((r) => <Row key={r.id}><div className="flex flex-wrap justify-between gap-2"><p className="font-semibold">{r.kind === 'rework' ? 'Rework: ' : ''}{r.step}, {r.performed_by_name}</p><Badge tone={r.state === 'approved' ? 'ok' : r.state === 'refused' ? 'danger' : 'warn'}>{r.state === 'approved' ? 'Confirmed' : r.state === 'refused' ? 'Refused' : 'To be confirmed'}</Badge></div><p className="num text-muted">{fmtDateTime(r.started_at)} to {fmtDateTime(r.stopped_at)}, quantity {fmtNumber(r.quantity)}{Number(r.machine_minutes) ? `, ${fmtNumber(r.machine_minutes)} machine minutes` : ''}</p><p>{r.note}</p>{r.problem ? <p className="text-danger">{r.problem}</p> : null}{r.decision_note ? <p className="text-muted">{r.decision_note}</p> : null}</Row>) : <Empty>No work is recorded yet.</Empty>}</Section>
    </>
  );
}

/** Each unit with every inspection it had. */
export function UnitsView({ o }: { o: WorkOrder }) {
  const { can } = o, base = { order_id: o.id }, loose = (u: WorkUnit) => !['accepted', 'cancelled', 'scrapped', 'lost'].includes(u.state), rework = o.steps.map((s) => ({ value: s.id, label: s.title }));
  const send = can.store && o.origin !== 'prototype' ? unitOptions(o, (u) => u.free) : [], decided = o.units.filter((u) => u.inspections.length), first = decided.filter((u) => u.inspections[0]?.result === 'pass').length;
  return (
    <Section title="Units" count={o.units.length} action={<span className="flex flex-wrap gap-2">
      {send.length ? <Do op="workshop.dispatch" size="sm" variant="primary" base={base} label="Send out" title="Send accepted units out" description="They arrive when the receiver confirms them in Stock." fields={[pick('line_id', 'To', o.lines.filter((l) => l.sent < Number(l.quantity)).map((l) => ({ value: l.id, label: `${l.destination}${l.project_ref ? `, ${l.project_ref}` : ''}` })), { required: true }), many('unit_ids', 'Units', send, { required: true }), day('expected_on', 'Expected on', undefined, { required: true }), text('contact', 'Contact at the destination')]} /> : null}
      {can.hold && o.units.some(loose) ? <Do op="workshop.hold" size="sm" base={base} label="Hold units" title="Hold units" fields={[many('unit_ids', 'Units', unitOptions(o, (u) => loose(u) && !u.hold_reason), { required: true }), note('Why', true, 'reason'), person('owner_id', 'Who settles it', null, { required: false }), day('review_on', 'Look again on', undefined, { required: true })]} /> : null}
      {can.hold && o.units.some((u) => u.hold_reason) ? <Do op="workshop.hold" size="sm" base={{ ...base, release: true }} label="Lift a hold" title="Lift a hold" fields={[many('unit_ids', 'Units', unitOptions(o, (u) => Boolean(u.hold_reason)), { required: true }), note('What was found', true, 'reason')]} /> : null}</span>}>
      <Row><p>Passed at the first inspection: <strong className="num">{decided.length ? `${first} of ${decided.length}` : 'No eligible records'}</strong></p></Row>
      {o.units.length ? o.units.map((u) => (
        <Row key={u.id} emphasis={can.review && u.state === 'ready'}>
          <div className="flex flex-wrap justify-between gap-2"><p className="font-semibold">{u.serial ? <Link className={LINK} href={`/workshop/trace?q=${encodeURIComponent(u.serial)}`}>{u.serial}</Link> : `Unit ${u.no}`}{Number(u.quantity) !== 1 ? <span className="num">, {qty(u.quantity, o.unit)}</span> : null}</p><StateBadge kind="ws_unit" state={u.state} /></div>
          {u.hold_reason || u.hold_owner_name ? <p className="text-danger">{u.hold_reason ?? 'Waits for a decision'}. {u.hold_owner_name}{u.hold_review_on ? `, look again on ${fmtDate(u.hold_review_on)}` : ''}</p> : null}
          {u.inspections.map((x) => <div key={x.id} className="mt-1"><p><span className="num text-muted">Inspection {x.attempt}:</span> <strong>{RESULT[x.result]}</strong>, {x.reviewer_name}, <span className="num">{fmtDateTime(x.at)}</span>{x.note ? `. ${x.note}` : ''}</p>{x.values?.length ? <p className="num text-muted">{x.values.map((v) => `${o.checks.find((k) => k.id === v.check_id)?.title ?? 'Check'}: ${v.value}`).join(' · ')}</p> : null}<DocRef doc={x.document} /></div>)}
          <Buttons>
            {can.review && ['ready', 'held'].includes(u.state) && !u.hold_reason ? <Do op="workshop.inspect" kit="inspect" size="sm" variant={u.state === 'ready' ? 'primary' : undefined} base={{ unit_id: u.id }} label={u.attempts ? 'Record the retest' : 'Inspect'} title={`Inspect ${unitName(u)}`} description="Enter what you measured. A value outside the rule cannot pass." fields={[rows('values', 'Checks', [{ name: 'check_id', label: 'Check', options: o.checks.map((k) => ({ value: k.id, label: `${k.title}${k.unit ? ` (${k.unit})` : ''}` })) }, { name: 'value', label: 'Measured' }], { required: true, defaultRows: o.checks.map((k) => ({ check_id: k.id, value: '' })) }), pick('result', 'Result', options(RESULT), { required: true }), note('Note', false, 'note', 'Required for hold and failed.'), person('owner_id', 'Who settles it when it does not pass', null, { required: false }), day('review_on', 'Look again on'), day('expires_on', 'Good until'), file('document_id', 'Inspection record', { required: true })]} /> : null}
            {can.tec && ['held', 'rejected'].includes(u.state) ? <Do op="workshop.settle" kit="settle" size="sm" variant="primary" base={{ unit_id: u.id }} label="Decide" title={`Decide on ${unitName(u)}`} fields={[pick('decision', 'What happens to it', [{ value: 'rework', label: 'Rework it' }, { value: 'scrap', label: 'Scrap it' }, { value: 'replace', label: 'Scrap it and make another' }], { required: true }), note('Why and how')]} /> : null}
            {can.work && u.state === 'held' && !u.hold_reason && rework.length ? <Do op="workshop.run" size="sm" base={{ kind: 'rework', unit_ids: [u.id] }} label="Record rework" title={`Rework of ${unitName(u)}`} fields={[pick('step_id', 'Operation', rework, { required: true }), moment('started_at', 'Started'), moment('stopped_at', 'Stopped'), note('What was done'), file('document_id', 'Evidence')]} /> : null}
          </Buttons>
        </Row>)) : <Empty>Units appear when they are presented for inspection.</Empty>}
    </Section>
  );
}

export function Changes({ o }: { o: WorkOrder }) {
  const { can } = o, base = { order_id: o.id }, free = unitOptions(o, (u) => ['making', 'ready', 'held'].includes(u.state) && !u.hold_reason), names = (ids: string[]) => ids.map((id) => o.units.find((u) => u.id === id)).filter((u): u is WorkUnit => Boolean(u)).map(unitName).join(', ');
  const started = unitOptions(o, (u) => ['making', 'ready', 'held', 'rejected'].includes(u.state));
  return (
    <>
      <Section title="Changes of the definition" count={o.changes.length} className="mb-5" action={can.change && o.definitions.length ? <Do op="workshop.change" size="sm" base={base} label="Use another revision" title="Use another revision" description="Unstarted work waits until the technical authority decides." fields={[pick('definition_id', 'New revision', o.definitions, { required: true }), note('Why', true, 'reason'), note('Effect on material, time and finished parts', true, 'effects')]} /> : null}>
        {o.changes.length ? o.changes.map((x) => <Row key={x.id} emphasis={x.state !== 'done'}>
          <div className="flex flex-wrap justify-between gap-2"><p className="font-semibold">Revision {x.from} to {x.to}</p><Badge tone={x.state === 'done' ? 'ok' : 'warn'}>{x.state === 'open' ? 'To be decided' : x.state === 'decided' ? 'Decided, work waits' : 'In use'}</Badge></div>
          <p>{x.reason}</p><p className="text-muted">Effect: {x.effects}</p><p className="num text-muted">{x.started} started, {x.outstanding} not started. {x.opened_by_name}</p>{x.decision ? <p>Decision: {x.decision}{x.decided_by_name ? ` (${x.decided_by_name})` : ''}</p> : null}{x.receipt ? <p className="text-muted">Received by: {x.receipt}</p> : null}
          <Buttons>
            {x.state === 'open' && can.tec ? <Do op="workshop.change_decide" size="sm" variant="primary" base={{ change_id: x.id }} label="Decide" title="Decide on the started units" fields={[...(o.units.length ? [many('stay', 'Keep the earlier revision', started), many('rework', 'Rework to the new revision', started)] : [number('stay_quantity', 'How many keep the earlier revision', 0)]), note('Decision and reason', true, 'decision')]} /> : null}
            {x.state === 'decided' && can.lead ? <Do op="workshop.restart" size="sm" variant="primary" base={{ change_id: x.id }} label="Start work again" title="Start work again" fields={[note('Who received the new drawing', true, 'receipt')]} /> : null}
          </Buttons></Row>) : <Empty>The order still uses the definition it started with.</Empty>}</Section>
      <Section title="Work outside" count={o.outside.length} action={can.lead && free.length ? <Do op="workshop.outside" size="sm" base={base} label="Send units to another company" title="Work outside" fields={[text('vendor', 'Company', '', { required: true }), text('custodian', 'Person who receives them', '', { required: true }), note('Work to be done', true, 'work'), text('reference', 'Order reference', '', { required: true }), many('unit_ids', 'Units', free, { required: true }), day('sent_on', 'Sent on', undefined, { required: true }), day('due_on', 'Back by', undefined, { required: true }), note('Condition when they leave', true, 'condition'), file('document_id', 'Dispatch record', { required: true })]} /> : null}>
        {o.outside.length ? o.outside.map((x) => { const left = x.unit_ids.filter((id) => !x.back_ids.includes(id)); return <Row key={x.id} emphasis={x.state === 'out'}>
          <div className="flex flex-wrap justify-between gap-2"><p className="font-semibold">{x.vendor}: {x.work}</p><Badge tone={x.state === 'out' ? 'warn' : 'ok'}>{x.state === 'out' ? `${left.length} outside` : 'Closed'}</Badge></div><p className="num text-muted">{x.ref}, {x.reference}. With {x.custodian}. {fmtDate(x.sent_on)} to {fmtDate(x.due_on)}</p>{left.length ? <p>Outside: {names(left)}</p> : null}{x.back_note ? <p className="whitespace-pre-line">{x.back_note}</p> : null}{x.missing_note ? <p className="text-danger">{x.missing_note}</p> : null}
          {x.state === 'out' && can.lead ? <Buttons><Do op="workshop.outside" size="sm" variant="primary" base={{ outside_id: x.id }} label="Record what came back" title="What came back" fields={[many('unit_ids', 'Units', o.units.filter((u) => left.includes(u.id)).map((u) => ({ value: u.id, label: unitName(u) }))), text('condition', 'Condition'), check('close', 'Close it. The others will not come back'), { ...note('What happened to the others', true, 'missing_note'), showIf: { field: 'close', equals: true } }]} /></Buttons> : null}</Row>; }) : <Empty>No unit is with another company.</Empty>}</Section>
    </>
  );
}

export function Costs({ o }: { o: WorkOrder }) {
  const { can } = o, last = o.costs?.[0], back = o.uses.filter((u) => u.state === 'accepted' && u.lines.some((l) => ['offcut', 'uncut'].includes(l.kind)));
  return (
    <>
      <Decision approval={o.cost_approval} title="Decision of Finance" />
      <Section title="Cost sheets" count={o.costs?.length} action={can.cost && !isOpen(o.cost_approval) ? <Do op="workshop.cost" size="sm" variant="primary" base={{ order_id: o.id }} label={last ? 'Prepare a new version' : 'Prepare the cost sheet'} title="Cost sheet" description="Enter the verified value of each issue, return and outside job. Working time comes from the confirmed entries and the approved rates. A value you leave empty is shown as missing." fields={[text('currency', 'Currency', last?.currency ?? 'ETB', { required: true }),
        ...(o.issues.length ? [rows('issued', 'Value of issued material', [{ name: 'issue_id', label: 'Issue', options: o.issues.map((x) => ({ value: x.id, label: `${x.item}, ${qty(x.received ?? x.quantity, x.unit)} (${x.ref})` })) }, { name: 'amount', label: 'Value', type: 'number', optional: true }], { defaultRows: o.issues.map((x) => ({ issue_id: x.id, amount: '' })) })] : []),
        ...(back.length ? [rows('returned', 'Value of returned material', [{ name: 'closing_id', label: 'Return', options: back.map((x) => ({ value: x.id, label: `${x.item} (${x.issue})` })) }, { name: 'amount', label: 'Value', type: 'number', optional: true }], { defaultRows: back.map((x) => ({ closing_id: x.id, amount: '' })) })] : []),
        ...(o.outside.length ? [rows('outside', 'Verified amounts of other companies', [{ name: 'outside_id', label: 'Work', options: o.outside.map((x) => ({ value: x.id, label: `${x.vendor} (${x.ref})` })) }, { name: 'amount', label: 'Amount', type: 'number', optional: true }], { defaultRows: o.outside.map((x) => ({ outside_id: x.id, amount: '' })) })] : []),
        rows('shares', 'Accepted units for each destination', [{ name: 'line_id', label: 'Destination', options: o.lines.map((l) => ({ value: l.id, label: `${l.project_ref ?? 'Company stock'}, ${l.destination}` })) }, { name: 'units', label: 'Units', type: 'number', optional: true }], { help: 'Fill this in when fewer units were accepted than ordered.', defaultRows: o.lines.map((l) => ({ line_id: l.id, units: String(l.quantity) })) })]} /> : null}>
        {o.costs?.length ? o.costs.map((x) => <div key={x.id} id={x.id}><Row>
          <div className="flex flex-wrap justify-between gap-2"><p className="font-semibold">Version {x.version}: <span className="num">{fmtMoney(x.total, x.currency)}</span></p><StateBadge kind="ws_cost" state={x.state} /></div>
          <p className="num">{[['Material', x.material], ['Work', x.labor], ['Machines', x.machine], ['Other companies', x.external]].map(([l, v]) => `${l} ${fmtNumber(v) || '0'}`).join(' · ')}</p>
          <p className="num">{fmtNumber(x.accepted) || '0'} accepted, {x.each !== null ? `${fmtMoney(x.each, x.currency)} for one` : 'No eligible records'}</p>
          {x.allocation.length ? <ul className="num mt-1 text-muted">{x.allocation.map((a) => <li key={a.line_id}>{a.to}: {fmtNumber(a.units)} units, {fmtMoney(a.amount, x.currency)}</li>)}</ul> : null}
          {x.missing.length ? <div className="mt-1 text-danger"><p className="font-semibold">Missing</p><ul className="list-disc pl-5">{x.missing.map((m) => <li key={m}>{m}</li>)}</ul></div> : null}{x.reason ? <p>{x.reason}</p> : null}<p className="text-muted">{x.prepared_by_name}, {fmtDate(x.prepared_at)}{x.decided_by_name ? `. Decided by ${x.decided_by_name}` : ''}</p>
        </Row></div>) : <Empty>No cost sheet is prepared yet.</Empty>}</Section>
    </>
  );
}
