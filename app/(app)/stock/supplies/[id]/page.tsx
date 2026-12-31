import Link from 'next/link';
import { notFound } from 'next/navigation';
import { projectChoices, projectOptions } from '@/lib/data';
import { fmtDate, fmtDateTime } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { OWNERS, choose, type SupplyDetail } from '@/lib/stock';
import { Action, type FieldSpec } from '@/components/action';
import { History } from '@/components/decision';
import { DocRef, LINK, note, pick, text } from '@/components/engineering/shared';
import { choices, day, Figures, isId, List, number, paper, placeText, qty } from '@/components/stock/shared';
import { Badge, Empty, Facts, PageHeader, RowLink, Section, Split, StateBadge } from '@/components/ui/display';
import { StepPanel } from '@/components/buying/steps';
import { Meters } from '@/components/buying/meters';

export const metadata = { title: 'Delivery' };

export default async function SupplyPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = isId(id) ? await read<SupplyDetail | null>('get_stock_supply', { p_id: id }) : null;
  if (!d) notFound();
  const { supply: s, can } = d;
  const t = s.totals;
  const [places, people, projects, file, approved] = await Promise.all([can.receive || can.edit ? choices('places') : [], can.edit ? choices('people') : [], can.edit ? projectOptions() : [], can.edit && s.project_id ? projectChoices(s.project_id) : null, can.edit && s.project_id ? choices('submittals', s.project_id) : []]);
  const waiting = d.units.filter((u) => u.places.some((p) => p.status === 'inspection'));
  const step = s.state === 'closed' ? 'This delivery is closed.' : waiting.length ? (can.inspect ? 'Inspect what arrived. Only accepted goods can be used.' : can.is_buyer ? 'Goods wait for inspection. You bought them, so somebody else inspects.' : 'Goods wait for inspection.') : t.undelivered > 0 ? `${qty(t.undelivered, s.unit)} still to come${s.expected_on ? `, expected ${fmtDate(s.expected_on)}` : ''}.` : t.still_needed > 0 ? 'Everything arrived, but not all of it was accepted.' : 'Everything arrived and was accepted.';
  const receive: FieldSpec[] = [
    number('quantity', `Quantity that arrived (${s.unit})`, t.undelivered || null, { help: 'Count it. Do not copy the delivery note.' }), pick('location_id', 'Where it is', places, { required: true, defaultValue: s.location_id }), paper('Delivery note', { project: s.project_id, cls: 'FILE.A35' }),
    ...(s.tracking === 'serial' ? [{ name: 'serials', label: 'Serial numbers, one per line', type: 'lines' } as FieldSpec, text('no_serial_reason', 'Why a serial number is missing', '', { help: 'Only for units without one.' })] : []),
    ...(['lot', 'reel'].includes(s.tracking) || s.needs_expiry ? [text('lot_no', 'Lot or reel number', '')] : []), ...(s.needs_expiry ? [day('expires_on', 'Expires on', '', { required: true })] : []),
    text('bin', 'Shelf or bin', ''), text('damage', 'Visible damage', '', { type: 'textarea' }), ...(t.returned > 0 ? [{ name: 'replacement', label: 'It replaces goods that were returned', type: 'checkbox' } as FieldSpec] : []), { name: 'arrived_at', label: 'When it arrived', type: 'datetime', help: 'Leave empty for now.' },
    pick('owner_kind', 'Who owns it', choose(OWNERS), { defaultValue: 'company', required: true }), { ...text('owner_name', 'Name of the owner', '', { help: 'Needed when it is not the company.' }) }, day('owner_due_on', 'Return to the owner by', ''),
  ];
  const receiving = can.receive && !waiting.length && t.undelivered > 0;
  return (
    <>
      <PageHeader back={{ href: '/stock?view=deliveries', label: 'Deliveries' }} kicker={<><span className="num">{s.ref}</span> · {s.supplier}, {s.order_reference}</>} title={s.item} state={<><StateBadge kind="stock_record" state={s.state} />{s.late ? <Badge tone="danger">Late</Badge> : null}</>} />
      <StepPanel text={receiving ? `${step} Record what arrives.` : step} idle={s.state === 'closed' || (!waiting.length && !(t.undelivered > 0) && !(t.still_needed > 0))} mine={(waiting.length > 0 && can.inspect) || receiving} to={waiting.length > 0 && s.state !== 'closed' && { href: '#units', label: waiting.length === 1 ? 'See what waits' : `See the ${waiting.length} that wait` }}>
        {can.receive ? <Action label="Receive goods" variant={receiving ? 'primary' : 'secondary'} operation="supply.receive" base={{ supply_id: s.id }} description="Received is not accepted. The goods wait for inspection." fields={receive} /> : null}
        {can.edit ? <Action label="Edit" operation="supply.save" base={{ supply_id: s.id }} fields={[...(['item_id'] as const).map((k): FieldSpec => pick(k, 'Item', [{ value: s.item_id, label: s.item }], { required: true, defaultValue: s.item_id })), number('quantity', 'Quantity ordered', s.quantity), text('supplier', 'Supplier', s.supplier, { required: true }), text('order_reference', 'Order reference', s.order_reference, { required: true }), pick('buyer_id', 'Who bought it', people, { required: true, defaultValue: s.buyer_id }), pick('location_id', 'Where it arrives', places, { required: true, defaultValue: s.location_id }), pick('project_id', 'For project', projects, { defaultValue: s.project_id ?? '' }), ...(file ? [pick('package_id', 'Work package', file.packages, { defaultValue: s.package_id ?? '' }), pick('submittal_id', 'Approved model', approved, { defaultValue: s.submittal_id ?? '' })] : []), day('expected_on', 'Expected on', s.expected_on), note('Why it changes', false, 'reason')]} /> : null}
        {can.close ? <Action label="Close" operation="supply.close" base={{ supply_id: s.id }} description="Use it when nothing more will come. A shortfall stays on the record." fields={[note('Reason', true, 'reason')]} /> : null}
      </StepPanel>
      <Section className="mb-5"><Meters whole={Number(t.ordered)} items={[{ label: 'Arrived', value: Number(t.arrived), text: `${qty(t.arrived)} of ${qty(t.ordered, s.unit)}` }, { label: 'Accepted', value: Number(t.accepted), text: `${qty(t.accepted)} of ${qty(t.ordered, s.unit)}`, tone: 'ok' }]} /></Section>
      <Figures items={[['returned to the supplier', qty(t.returned)], ['to inspect', qty(t.waiting)], ['on hold or rejected', qty(Number(t.held) + Number(t.rejected)), Number(t.held) + Number(t.rejected) > 0], ['still to be delivered', qty(t.undelivered)], ['still needed', qty(t.still_needed)]]} />
      <Split side={<>
        <Section title="Details" className="mb-5"><Facts items={[['Item', <Link key="i" className={LINK} href={`/stock/items/${s.item_id}`}>{s.item} ({s.item_ref})</Link>], ['For', s.project ?? 'Company stock'], ['Work package', s.package], ['Approved model', s.submittal], ['Arrives at', s.place], ['Order', d.order ? d.order.readable ? <Link key="o" className={LINK} href={`/purchasing/orders/${d.order.id}`}>{d.order.po_no}</Link> : d.order.po_no : null], ['Bought by', s.buyer], ['Expected', fmtDate(s.expected_on)], ['Inspection', s.technical ? 'By an engineer' : 'By a custodian who did not buy it'], ['Certificate', s.needs_certificate ? 'Needed for every batch' : null], ['Why it was closed', s.close_reason]]} /></Section>
        <Section title="History" count={d.history.length}><History events={d.history} /></Section>
      </>}>
        <Section title="What arrived" count={d.receipts.length} className="mb-5">{d.receipts.length ? d.receipts.map((r) => <div key={r.id} className="border-b border-rule px-4 py-3 text-sm"><p><span className="num font-semibold">{qty(r.quantity, s.unit)}</span> at {r.place}, <span className="num">{fmtDateTime(r.arrived_at)}</span>{r.replacement ? ' · replacement' : ''}</p><p className="text-muted"><span className="num">{r.ref}</span> · {r.received_by_name}{r.damage ? <span className="font-semibold text-danger"> · {r.damage}</span> : null}</p>{r.document ? <DocRef doc={r.document} files /> : null}</div>) : <Empty>Nothing has arrived.</Empty>}</Section>
        <Section id="units" title={s.tracking === 'serial' ? 'Units' : 'Lots'} count={d.units.length} className="mb-5"><List rows={d.units} empty="No unit is recorded yet.">{(u) => <RowLink key={u.id} href={`/stock/units/${u.id}`} emphasis={u.places.some((p) => p.status === 'inspection')} refText={u.ref} title={u.serial ?? u.lot_no ?? s.item} meta={u.places.map((p, n) => <span key={n}><span className="num">{qty(p.quantity, s.unit)}</span> {placeText(p)}</span>)} right={u.places.map((p, n) => <StateBadge key={n} kind="stock_status" state={p.status} />)} />}</List></Section>
      </Split>
    </>
  );
}
