import Link from 'next/link';
import { notFound } from 'next/navigation';
import { projectOptions } from '@/lib/data';
import { fmtDate, fmtDateTime, fmtMoney, todayInCompanyTz } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { CATEGORIES, CONDITIONS, METHODS, OWNERS, SCHEDULE_KINDS, SERVICE_KINDS, VALUE_STATES, choose, unitName, type UnitDetail, type UnitPlace } from '@/lib/stock';
import { Action } from '@/components/action';
import { History } from '@/components/decision';
import { DocRef, LINK, note, pick, text } from '@/components/engineering/shared';
import { CaseRow, ChangeRow, choices, day, isId, issueFields, List, Moves, number, paper, placeText, qty, ReportProblem, ServiceRow } from '@/components/stock/shared';
import { Button } from '@/components/ui/button';
import { Badge, Empty, Facts, Notice, PageHeader, Section, Split, StateBadge } from '@/components/ui/display';
import { StepPanel } from '@/components/buying/steps';

export const metadata = { title: 'Unit' };

const NEXT: Record<string, string> = {
  inspection: 'It has arrived and must be inspected before use.', accepted: 'Ready to use.', quarantine: 'On hold. An inspection decides whether it can be used.', rejected: 'Rejected. Return it to the supplier or ask to dispose of it.',
  issued: 'It is with a person.', transit: 'It is on the way. The receiver confirms it.', repair: 'It is away for service.', installed: 'It is installed.',
};
const linkOf = (p: UnitPlace) => (p.transfer_id ? `/stock/transfers/${p.transfer_id}` : p.service_id ? `/stock/services/${p.service_id}` : p.issue_id ? `/stock/issues/${p.issue_id}` : p.location_id ? `/stock/places/${p.location_id}` : null);

export default async function UnitPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = isId(id) ? await read<UnitDetail | null>('get_stock_unit', { p_id: id }) : null;
  if (!d) notFound();
  const { unit: u, can, me, places } = d;
  const single = u.tracking === 'serial';
  const base = { batch_id: u.id };
  const mine = (p: UnitPlace) => Boolean(p.location_id && me.keeps.includes(p.location_id));
  const here = places.filter((p) => p.location_id);
  const [allPlaces, projects, people, keepers] = await Promise.all([choices('places'), can.keeper || can.owner ? projectOptions() : [], can.keeper ? choices('people') : [], can.schedule ? choices('people') : []]);
  const today = todayInCompanyTz();
  const step = d.gone ? 'This unit is no longer in our care. Its record stays.' : u.held_by && places.some((p) => p.status === 'accepted') ? `Cannot be used: ${u.held_by}` : places.length === 1 ? NEXT[places[0].status] : 'It is in more than one place.';
  const inspect = can.assess && places.some((p) => p.status === 'inspection');
  const held = !inspect && can.assess && !d.gone && places.some((p) => p.status === 'quarantine');
  const due = !d.gone && (inspect || held || places.length === 1) && places.some((p) => ['inspection', 'quarantine', 'rejected', 'transit'].includes(p.status));
  return (
    <>
      <div>
        <PageHeader back={{ href: '/stock?view=items', label: 'Items' }} kicker={<><span className="num">{u.ref}</span> · {CATEGORIES[u.category]}</>} title={unitName(u)} state={<>{places.length === 1 ? <StateBadge kind="stock_status" state={places[0].status} /> : d.gone ? <StateBadge kind="stock_status" state="gone" /> : null}{u.owner_kind !== 'company' ? <Badge tone="gold">{u.owner_kind === 'unknown' ? 'Owner not known' : 'Not company property'}</Badge> : null}</>} />
        {!d.full ? <Notice title="You see the short record">The full history is open to the store, the engineers and the project this unit belongs to.</Notice> : null}
      </div>
      <StepPanel text={inspect ? 'Inspect it before anyone uses it.' : held ? 'Decide on the quantity that is on hold.' : step} idle={!due} mine={inspect || held} to={(inspect || held) && { href: '#places', label: 'Go to the inspection' }}>
        {can.report ? <ReportProblem batchId={u.id} locationId={here[0]?.location_id} places={allPlaces} /> : null}
        {can.holder && can.issue_id ? <Button asChild variant="secondary"><Link href={`/stock/issues/${String(can.issue_id)}`}>Return or report use</Link></Button> : null}
        {can.service ? <Action label="Request service" operation="service.request" base={{ ...base, location_id: here[0]?.location_id ?? undefined }} redirectTo="/stock/services/{service_id}" description="The unit goes on hold until it is tested again." fields={[pick('kind', 'Kind', choose(SERVICE_KINDS), { required: true, defaultValue: 'repair' }), note('What is wrong or due', true, 'symptom'), ...(single ? [] : [number('quantity', `Quantity (${u.unit})`, 1)])]} /> : null}
        {can.label ? d.label?.token ? <Button asChild variant="secondary"><Link href={`/stock/units/${u.id}/label`}>Show the label</Link></Button> : <Action label="Make a label" operation="stock.label" base={base} redirectTo={`/stock/units/${u.id}/label`} confirm="The label carries a code that opens this record for signed-in staff. It holds no other data." /> : null}
        {can.label && d.label?.token ? <Action label="Replace the label" operation="stock.label" base={base} redirectTo={`/stock/units/${u.id}/label`} description="The old label stops working." fields={[note('Why it is replaced', true, 'reason')]} /> : null}
      </StepPanel>

      <Split side={<>
        <Section title="Identity" className="mb-5" action={can.keeper && !d.gone ? <Action label="Update" size="sm" operation="stock.describe" base={base} fields={[text('bin', 'Shelf or bin', u.bin), day('commissioned_on', 'Put into service on', u.commissioned_on, { help: 'Only with a record that shows it.' }), paper('Record')]} /> : undefined}>
          <Facts items={[['Item', <Link key="i" className={LINK} href={`/stock/items/${u.item_id}`}>{u.item} ({u.item_ref})</Link>], ['Maker and model', [u.manufacturer, u.model].filter(Boolean).join(' ')], ['Serial number', u.serial ?? (single ? `None: ${u.no_serial_reason ?? 'not recorded'}` : null)], ['Lot', u.lot_no], ['Expires', fmtDate(u.expires_on)], ['Calibrated until', u.calibrated_until ? fmtDate(u.calibrated_until) : u.needs_calibration ? 'No valid calibration' : null], ['Condition', u.condition ? CONDITIONS[u.condition] ?? u.condition : null], ['Shelf or bin', u.bin], ['In service since', u.commissioned_on ? fmtDate(u.commissioned_on) : null], ['Parts', u.parts.join(', ')], ['Cut from', u.parent ? <Link key="p" className={LINK} href={`/stock/units/${u.parent.id}`}>{u.parent.ref}</Link> : null], ['Pieces', u.pieces.length ? <span key="c" className="flex flex-wrap gap-x-3">{u.pieces.map((c) => <Link key={c.id} className={LINK} href={`/stock/units/${c.id}`}>{c.ref}{c.quantity !== null ? `, ${qty(c.quantity, u.unit)}` : ''}</Link>)}</span> : null],
            ['Arrived', u.receipt ? <span key="r">{fmtDate(u.receipt.arrived_at)} from {u.receipt.supplier}, {u.receipt.readable ? <Link className={LINK} href={`/stock/supplies/${u.receipt.supply_id}`}>{u.receipt.supply_ref}</Link> : u.receipt.supply_ref}</span> : u.origin === 'opening' ? 'Existed before the platform (opening count)' : null], ['Delivery note', u.receipt?.document ? <DocRef key="dn" doc={u.receipt.document} files /> : null]]} />
        </Section>
        <Section title="Owner" className="mb-5" action={can.owner && !d.gone ? <Action label="Change" size="sm" operation="stock.owner" base={base} fields={[pick('owner_kind', 'Who owns it', choose(OWNERS).filter((o) => o.value !== 'unknown'), { required: true, defaultValue: u.owner_kind === 'unknown' ? '' : u.owner_kind }), text('owner_name', 'Name of the owner', u.owner_name, { help: 'Leave empty for the company.' }), pick('for_project_id', 'Only for project', projects), day('owner_due_on', 'Return to the owner by', u.owner_due_on), note('Why it changes', true, 'reason'), paper('Proof of ownership', { required: true })]} /> : undefined}>
          <Facts items={[['Belongs to', u.owner_name ?? OWNERS[u.owner_kind]], ['Only for project', u.for_project], ['Goes back by', u.owner_due_on ? fmtDate(u.owner_due_on) : null], ['Proof', u.title_document ? <DocRef key="t" doc={u.title_document} files /> : null]]} />
        </Section>

        {d.cases.length ? <Section title="Discrepancies" count={d.cases.length} className="mb-5">{d.cases.map((c) => <CaseRow key={c.id} x={c} />)}</Section> : null}
        {d.disposal ? <Section title="Disposal" className="mb-5"><ChangeRow x={d.disposal} /></Section> : null}
        {d.documents.length ? <Section title="Papers" count={d.documents.length} className="mb-5"><ul>{d.documents.map((x) => <li key={x.id} className="border-b border-rule px-4 py-2 text-sm"><DocRef doc={x} files /></li>)}</ul></Section> : null}
        {d.full ? <Section title="History" count={d.history.length}><History events={d.history} /></Section> : null}
      </>}>
        <Section id="places" title="Where it is now" className="mb-5">
          {places.length === 0 ? <Empty>Nowhere in our care{d.last_seen ? `. Last movement ${fmtDateTime(d.last_seen)}` : ''}.</Empty> : places.map((p, n) => {
            const href = p.open ? linkOf(p) : null; const at = { ...base, location_id: p.location_id };
            const q = number('quantity', `Quantity (${u.unit})`, p.quantity);
            return (
              <div key={n} className="border-b border-rule px-4 py-3 text-sm">
                <div className="flex flex-wrap items-center justify-between gap-2"><p>{href ? <Link className={LINK} href={href}>{placeText(p)}</Link> : <span className="font-semibold">{placeText(p)}</span>}{!single ? <span className="num font-semibold"> · {qty(p.quantity, u.unit)}</span> : null}</p><StateBadge kind="stock_status" state={p.status} /></div>
                <p className="text-muted">{[p.keeper ? `Kept by ${p.keeper}` : null, p.project, p.due_on ? `due ${fmtDate(p.due_on)}` : null, u.bin && p.location_id ? u.bin : null].filter(Boolean).join(' · ')}</p>
                <div className="mt-2 flex flex-wrap gap-2 empty:hidden">
                  {['inspection', 'quarantine'].includes(p.status) && can.assess ? <Action label="Inspect" variant="primary" size="sm" operation="stock.assess" base={{ ...at, bucket: p.status }} description={`${qty(p.quantity, u.unit)} to decide. The three figures must add up to what you inspected.`} fields={[number('accepted', `Good to use (${u.unit})`, p.quantity, { required: false }), number('held', `On hold (${u.unit})`, 0, { required: false }), number('rejected', `Rejected (${u.unit})`, 0, { required: false }), paper('Inspection record', { required: u.technical }), note('Findings', false, 'note', 'Needed when something is held or rejected.')]} /> : null}
                  {p.status === 'accepted' && mine(p) ? <Action label="Give out" variant="primary" size="sm" operation="issue.send" base={at} redirectTo="/stock/issues/{issue_id}" description="The receiver confirms it. Reserved quantities are given out from the request." fields={issueFields({ quantity: single ? 1 : p.quantity, unit: u.unit, today, projects, holders: people })} /> : null}
                  {['accepted', 'inspection'].includes(p.status) && can.hold ? <Action label="Put on hold" size="sm" operation="stock.hold" base={at} fields={[q, note('Reason', true, 'reason')]} /> : null}
                  {['quarantine', 'rejected'].includes(p.status) && mine(p) && u.receipt ? <Action label="Return to the supplier" size="sm" operation="supply.return" base={{ ...at, bucket: p.status }} fields={[q, paper('Return note or shipping record', { required: true }), note('Why it goes back')]} /> : null}
                  {mine(p) && ['client', 'lessor', 'supplier'].includes(u.owner_kind) ? <Action label="Give back to the owner" size="sm" operation="stock.handback" base={{ ...at, bucket: p.status }} fields={[q, text('recipient', 'Who took it', '', { required: true }), paper('Signed return', { required: true }), note('Note', false)]} /> : null}
                  {['quarantine', 'rejected'].includes(p.status) && mine(p) && u.owner_kind === 'company' ? <Action label="Ask to dispose" size="sm" operation="disposal.submit" base={{ ...at, bucket: p.status }} redirectTo="/stock/changes/{disposal_id}" description="Management and finance decide. Nothing leaves before that." fields={[q, pick('method', 'How', choose(METHODS), { required: true }), note('Reason', true, 'reason'), note('Condition', true, 'condition'), paper('Photo or condition report', { required: true })]} /> : null}
                </div>
              </div>
            );
          })}
        </Section>

        {d.services.length ? <Section title="Service history" count={d.services.length} className="mb-5">{d.services.map((s) => <ServiceRow key={s.id} x={s} />)}</Section> : null}

        {single || d.schedules.length ? <Section id="dates" title="Service, warranty and life" count={d.schedules.length} className="mb-5" action={can.schedule ? <Action label="Add a date" size="sm" operation="schedule.save" base={base} description="Each date comes from a document, such as the manual or the warranty certificate." fields={[pick('kind', 'Kind', choose(SCHEDULE_KINDS), { required: true }), text('title', 'What is due', '', { required: true }), day('next_on', 'Next date'), text('every_days', 'Repeats every (days)', '', { type: 'number' }), text('next_reading', 'Or at a meter reading of', '', { type: 'number' }), text('every_reading', 'Repeats every (reading)', '', { type: 'number' }), text('reading_unit', 'Meter unit', '', { help: 'For example h or km.' }), pick('owner_id', 'Who arranges it', keepers, { required: true }), paper('Source document', { required: true }), text('source_page', 'Page', '')]} /> : undefined}>
          <List rows={d.schedules} empty="No date is recorded.">{(s) => <div key={s.id} className="border-b border-rule px-4 py-3 text-sm"><div className="flex flex-wrap items-center justify-between gap-2"><p><span className="font-semibold">{s.title}</span> · {SCHEDULE_KINDS[s.kind]}</p><span className="num">{!s.is_active ? 'Ended' : [s.next_on ? fmtDate(s.next_on) : null, s.next_reading ? `at ${qty(s.next_reading, s.reading_unit)}` : null].filter(Boolean).join(' or ')}</span></div><p className="text-muted">With {s.owner_name}{s.every_days ? <span className="num"> · every {s.every_days} days</span> : null}{s.source ? <> · <DocRef doc={s.source} />{s.source_page ? <span className="num"> page {s.source_page}</span> : null}</> : null}</p>{s.is_active && can.schedule ? <div className="mt-2"><Action label="End it" size="sm" operation="schedule.end" base={{ schedule_id: s.id }} fields={[note('Reason', true, 'reason')]} /></div> : null}</div>}</List>
        </Section> : null}
        {single ? <Section title="Meter readings" count={d.readings.length} className="mb-5" action={can.reading ? <Action label="Record a reading" size="sm" operation="reading.record" base={base} fields={[number('reading', 'Reading'), text('unit', 'Unit', d.readings[0]?.unit, { required: true, help: 'For example h or km.' }), day('read_on', 'Read on', today), { name: 'is_reset', label: 'The meter was replaced or reset', type: 'checkbox' }, { ...note('What happened to the meter', true, 'reason'), showIf: { field: 'is_reset', equals: true } }]} /> : undefined}>
          <List rows={d.readings} empty="No reading is recorded.">{(r) => <p key={`${r.read_on}${r.total}`} className="border-b border-rule px-4 py-2 text-sm"><span className="num font-semibold">{qty(r.reading, r.unit)}</span> on <span className="num">{fmtDate(r.read_on)}</span><span className="text-muted"> · total {qty(r.total, r.unit)} · {r.by}{r.is_reset ? ` · meter reset: ${r.reason}` : ''}</span></p>}</List>
        </Section> : null}

        {d.values ? <Section id="cost" title="Cost" count={d.values.length} className="mb-5" action={can.value && !d.gone ? <Action label="Record the cost" size="sm" operation="stock.value" base={base} description="This changes no quantity. Leave it as not known until there is a basis; never enter zero for a missing invoice." fields={[pick('status', 'How sure', choose(VALUE_STATES).filter((v) => v.value !== 'outside'), { required: true }), text('amount', 'Amount for the whole unit or lot', '', { type: 'number' }), text('currency', 'Currency', 'ETB'), text('basis', 'Basis', '', { help: 'For example the invoice, or how the estimate was made.' }), day('valued_on', 'As of'), text('account_ref', 'Account reference', ''), paper('Invoice or other proof', { help: 'Required for a verified cost.' })]} /> : undefined}>
          <List rows={d.values} empty="Nothing is recorded.">{(v) => <div key={v.version} className="flex flex-wrap items-start justify-between gap-2 border-b border-rule px-4 py-3 text-sm"><div><p className="num font-semibold">{v.amount !== null ? fmtMoney(v.amount, v.currency) : VALUE_STATES[v.status]}</p><p className="text-muted">{[v.basis, v.valued_on ? `as of ${fmtDate(v.valued_on)}` : null, v.recorded_by_name, v.account_ref].filter(Boolean).join(' · ')}</p>{v.document ? <DocRef doc={v.document} files /> : null}</div><StateBadge kind="stock_value" state={v.status} /></div>}</List>
        </Section> : null}
        {d.full ? <Section title="Movements" count={d.moves.length} className="mb-5"><Moves rows={d.moves} unit={false} /></Section> : null}
      </Split>
    </>
  );
}
