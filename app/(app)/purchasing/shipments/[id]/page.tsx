import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDate } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { BASES, CHARGES, MODES, STAGES, type ShipmentDetail } from '@/lib/buying';
import { choose } from '@/lib/stock';
import { Action, type FieldSpec } from '@/components/action';
import { GateList, History } from '@/components/decision';
import { DocRef, LINK, note, pick, text } from '@/components/engineering/shared';
import { shipmentFields } from '@/components/buying/fields';
import { amount, CaseRow, choices, InvoiceItem, LandedTable, money, paper, PaymentRow, stepRows, Steps } from '@/components/buying/shared';
import { day, isId, List, qty } from '@/components/stock/shared';
import { Badge, Facts, PageHeader, Section, Split, StateBadge } from '@/components/ui/display';
import { about, Decisions, StepPanel } from '@/components/buying/steps';
import { Journey } from '@/components/buying/journey';
import { Meters } from '@/components/buying/meters';

export const metadata = { title: 'Shipment' };

export default async function ShipmentPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = isId(id) ? await read<ShipmentDetail | null>('get_buy_shipment', { p_id: id }) : null;
  if (!d) notFound();
  const { shipment: s, can } = d;
  const missing = d.papers.filter((p) => p.state === 'open').length;
  const needed = d.papers.filter((p) => p.state !== 'not_required');
  const reviews = [...(d.charges ?? []).map((c) => c.review), ...d.invoices.map((v) => v.review)];
  const held = can.clear ? d.invoices.find((v) => v.state === 'held') : undefined;
  const [suppliers, edit] = await Promise.all([can.money ? choices('suppliers') : [], can.edit ? shipmentFields(d) : []]);
  const P = { cls: 'FILE.A34', company: 'FILE.C04' };
  const docs = { cls: 'FILE.C08', company: 'FILE.C08' };
  const step = held ? 'Decide if an invoice is a duplicate.' : ({ planned: can.release ? 'Check the goods, papers and inspections, then release the shipment.' : `${s.coordinator} releases the shipment before anything leaves.`, released: can.dispatch ? 'Record when the goods left.' : 'Released. The goods have not left yet.', moving: missing ? `On the way. ${missing} ${missing === 1 ? 'paper is' : 'papers are'} still missing.` : can.arrive ? 'On the way. Record the arrival when the goods are there.' : 'On the way. Everything is ready for the arrival.', arrived: 'Arrived. The store counts and inspects the goods, then this shipment is finished.', closed: 'This shipment is finished.', cancelled: 'This shipment was cancelled.' } as Record<string, string>)[s.state];
  const lines = [...new Map(d.lots.map((l) => [l.line_id, `${l.po_no}: ${l.what}`])).entries()].map(([value, label]) => ({ value, label }));
  const currency = d.landed?.currency;
  const charge = (from?: NonNullable<ShipmentDetail['charges']>[number]): FieldSpec[] => [
    pick('kind', 'Kind', choose(CHARGES), { required: true, defaultValue: from?.kind ?? '' }), text('description', 'Description', from?.description, { required: true }), pick('stage', 'How sure', choose(STAGES), { required: true, defaultValue: from ? 'actual' : 'estimate' }), amount('Amount', null, from?.amount), text('currency', 'Currency', from?.currency ?? currency, { required: true }),
    text('rate', `Exchange rate${currency ? ` to ${currency}` : ''}`, '', { type: 'number', help: 'Only for another currency.' }), day('rate_on', 'Date of the rate', ''), text('rate_source', 'Source of the rate', ''), text('recoverable', 'Tax the company gets back', '', { type: 'number', help: 'It is not part of the cost of the goods.' }),
    pick('basis', 'How it is shared between the goods', choose(BASES), { required: true, defaultValue: from?.basis ?? 'weight' }), { ...pick('line_id', 'For this line only', lines, { required: true, defaultValue: from?.line_id ?? '' }), showIf: { field: 'basis', equals: 'direct' } }, pick('supplier_id', 'Company that charges it', suppliers, { defaultValue: from?.supplier_id ?? '', help: 'Needed for an actual charge.' }),
    ...(from || s.state === 'closed' ? [text('override_reason', 'Why it changes', '', { type: 'textarea', required: true })] : []), paper('Invoice or assessment', { ...P, help: 'Needed for an actual charge.' }),
  ];
  return (
    <>
      <PageHeader back={{ href: '/purchasing?view=shipments', label: 'Shipments' }} kicker={<><span className="num">{s.ref}</span> · {MODES[s.mode]} · {s.origin} to {s.destination}</>} title={s.title} state={<><StateBadge kind="buy_shipment" state={s.state} />{s.late ? <Badge tone="danger">Late</Badge> : null}</>} />
      <Journey kind="buy_shipment" state={s.state} history={d.history} />
      <StepPanel text={step} reviews={reviews} idle={!held && ['closed', 'cancelled'].includes(s.state)} mine={Boolean(held || can.release || can.dispatch || (can.arrive && !missing))} to={held && { href: `#${held.id}`, label: 'Go to the invoice' }}>
        {can.release ? <Action label="Release" variant="primary" operation="shipment.release" base={{ shipment_id: s.id }} description="You confirm that these goods may leave." fields={[note('What you checked')]} /> : null}
        {can.dispatch ? <Action label="Record departure" variant="primary" operation="shipment.dispatch" base={{ shipment_id: s.id }} fields={[day('dispatched_on', 'Left on', '', { required: true }), day('forecast_on', 'Expected arrival', s.forecast_on, { required: true }), text('carrier_ref', 'Transport document number', s.carrier_ref, { required: true }), paper('Packing list or transport document', { ...docs, required: true })]} /> : null}
        {can.arrive ? <Action label="Record arrival" variant={missing ? 'secondary' : 'primary'} operation="shipment.arrive" base={{ shipment_id: s.id }} description="Arrived is not received. The store counts the goods next." fields={[day('arrived_on', 'Arrived on', '', { required: true }), note('Condition of the packages', false)]} /> : null}
        {can.edit ? <Action label="Edit" operation="shipment.save" base={{ shipment_id: s.id }} fields={edit} /> : null}
        {can.end ? <Action label={s.state === 'arrived' ? 'Finish' : 'Cancel the shipment'} variant={s.state === 'arrived' ? 'secondary' : 'danger'} operation="shipment.end" base={{ shipment_id: s.id }} fields={[note(s.state === 'arrived' ? 'How it ended' : 'Reason')]} /> : null}
      </StepPanel>
      <Split side={<>
        <Section title="Details" className="mb-5"><Facts items={[['Coordinator', [s.coordinator, s.backup].filter(Boolean).join(', backup ')], ['Processor', s.processor], ['Forwarder', s.forwarder], ['Transport reference', s.carrier_ref], ['Planned arrival', fmtDate(s.planned_on)], ['Expected arrival', s.arrived_on ? null : fmtDate(s.forecast_on)], ['Released', s.released_by_name ? `${s.released_by_name}: ${s.release_note}` : null], ['Left', s.dispatched_on ? fmtDate(s.dispatched_on) : null], ['Arrived', s.arrived_on ? fmtDate(s.arrived_on) : null]]} /></Section>
        {d.cases.length ? <Section title="Problems" count={d.cases.length} className="mb-5">{d.cases.map((x) => <CaseRow key={x.id} x={x} />)}</Section> : null}
        <Section title="History" count={d.history.length}><History events={d.history} /></Section>
      </>}>
        <Decisions items={[...(d.charges ?? []).map((c) => about(c.review, c.id)), ...d.invoices.map((v) => about(v.review, v.id))]} />
        <Section title="Goods" count={d.lots.length} className="mb-5">{d.lots.map((l) => <div key={l.id} className="flex flex-wrap items-start justify-between gap-3 border-b border-rule px-4 py-3 text-sm"><div><p className="font-semibold">{l.what}, <span className="num">{qty(l.quantity, l.unit)}</span>{l.replacement ? <span className="font-normal text-muted"> · replacement</span> : null}</p><p>{l.order_open ? <Link className={LINK} href={`/purchasing/orders/${l.order_id}`}>{l.po_no}</Link> : l.po_no}, {l.supplier}{l.supply_id && l.supply_open ? <> · <Link className={LINK} href={`/stock/supplies/${l.supply_id}`}>Receive and inspect</Link></> : null}</p><p className="num text-muted">Marks {l.marks}{l.packages ? `, ${l.packages} packages` : ''}{l.gross_kg ? `, ${qty(l.gross_kg)} kg gross` : ''}{l.volume_m3 ? `, ${qty(l.volume_m3)} m³` : ''}{l.handling ? `. ${l.handling}` : ''}</p></div><div className="ml-auto flex flex-col items-end gap-1">{l.factory_check ? Number(l.passed) >= Number(l.quantity) ? <Badge tone="ok">Passed at the factory</Badge> : <Badge tone="danger">Factory inspection missing</Badge> : null}{l.totals ? <span className="num text-muted">{qty(l.totals.arrived)} received in all</span> : null}</div></div>)}</Section>
        <Section title="Papers" count={d.papers.length} className="mb-5" action={can.work ? <Action size="sm" label="Add a paper" operation="shipment.paper" base={{ shipment_id: s.id }} fields={[text('name', 'Paper that is needed', '', { required: true }), text('source', 'Who says it is needed', ''), day('effective_on', 'Rule valid from', '')]} /> : undefined}>
          {needed.length ? <Meters whole={needed.length} items={[{ label: 'Papers received and checked', value: needed.length - missing, text: `${needed.length - missing} of ${needed.length}`, tone: 'ok' }]} /> : null}
          <List rows={d.papers} empty="No paper is listed. Ask the customs agent what this shipment needs.">{(p) => <div key={p.id} className="flex flex-wrap items-start justify-between gap-3 border-b border-rule px-4 py-3 text-sm"><div><p className="font-semibold">{p.name}</p>{p.source ? <p className="text-muted">Required by {p.source}{p.effective_on ? <span className="num">, rule of {fmtDate(p.effective_on)}</span> : null}</p> : null}{p.note ? <p>{p.note}</p> : null}<DocRef doc={p.document} files />{p.checked_by_name ? <p className="num text-muted">{p.checked_by_name}, {fmtDate(p.checked_at)}</p> : null}</div>
            <div className="flex items-center gap-2"><StateBadge kind="buy_check" state={p.state} />{can.work ? <Action size="sm" label="Update" title={p.name} operation="shipment.paper" base={{ paper_id: p.id }} fields={[pick('state', 'State', [{ value: 'verified', label: 'Received and checked' }, { value: 'not_required', label: 'Not needed for this shipment' }, { value: 'open', label: 'Still missing' }], { required: true, defaultValue: p.state }), text('source', 'Who confirmed the requirement', p.source), day('effective_on', 'Rule valid from', p.effective_on), note('Note', false, 'note', 'Needed when it is not required.'), paper('Document', docs)]} /> : null}</div></div>}</List></Section>
        <Section title="Steps" count={d.steps.length} className="mb-5" action={can.work ? <Action size="sm" label={d.steps.length ? 'Add steps' : 'Plan the steps'} operation="step.plan" base={{ shipment_id: s.id }} fields={[stepRows(d.steps.length ? [] : [['Collection', 'collection'], ['Transport', 'transport'], ['Customs clearance', 'clearance'], ['Inland transport', 'inland']])]} /> : undefined}>{d.steps.length ? <Steps rows={d.steps} can={can.work} project={null} planned={s.planned_on} /> : <p className="px-4 py-3 text-sm text-muted">No step is planned.</p>}</Section>
        {d.charges ? <Section title="Charges" count={d.charges.length} className="mb-5" action={can.money ? <Action size="sm" label="Add a charge" operation="charge.submit" base={{ shipment_id: s.id }} description="Finance approves each charge. It is then shared between the goods." fields={charge()} /> : undefined}>
          <List rows={d.charges} empty="No charge is recorded yet.">{(c) => <div key={c.id} id={c.id} className="border-b border-rule px-4 py-3 text-sm"><div className="flex flex-wrap items-start justify-between gap-3"><div><p className="font-semibold">{CHARGES[c.kind]}: {c.description}</p><p className="num text-muted">{c.ref}, {STAGES[c.stage].toLowerCase()}, {BASES[c.basis].toLowerCase()}{c.supplier ? `, ${c.supplier}` : ''}{c.replaces ? `, replaces ${c.replaces}` : ''}</p>{c.override_reason ? <p>{c.override_reason}</p> : null}<DocRef doc={c.document} files /></div><div className="ml-auto flex flex-col items-end gap-1"><StateBadge kind="buy_check" state={c.state} /><span className="num font-semibold">{money(c.amount, c.currency)}</span></div></div>
            {can.money && c.state === 'approved' ? <div className="mt-2 flex flex-wrap gap-2 empty:hidden"><Action size="sm" label="Replace" title="Replace this charge" operation="charge.submit" base={{ shipment_id: s.id, replaces_id: c.id }} fields={charge(c)} />
              {c.stage === 'actual' && c.supplier_id ? <><Action size="sm" label="Register the invoice" operation="invoice.save" base={{ charge_id: c.id }} fields={[text('number', 'Invoice number', '', { required: true }), day('issued_on', 'Dated', '', { required: true }), day('due_on', 'Due', ''), amount('Total', c.currency, c.amount), paper('Invoice', { ...P, required: true }), { name: 'bank_changed', label: 'It shows different bank details than before', type: 'checkbox' }]} />{Number(c.requested) < Number(c.amount) ? <Action size="sm" label="Ask to pay" operation="payment.submit" base={{ charge_id: c.id }} redirectTo="/purchasing/payments/{payment_id}" fields={[amount('Amount', c.currency, Number(c.amount) - Number(c.requested)), pick('invoice_id', 'Invoice', d.invoices.filter((v) => v.state === 'matched' && Number(v.open) > 0).map((v) => ({ value: v.id, label: `${v.number}, ${money(v.open, v.currency)}` }))), text('reason', 'Reason', c.description, { type: 'textarea', required: true })]} /> : null}</> : null}</div> : null}
            {c.review && c.review.request.state !== 'open' ? <GateList approval={c.review} /> : null}</div>}</List></Section> : null}
        {d.invoices.length ? <Section title="Invoices" count={d.invoices.length} className="mb-5">{d.invoices.map((v) => <div key={v.id} id={v.id}><InvoiceItem v={v} me={d.me.id} can={can} /></div>)}</Section> : null}
        {d.payments.length ? <Section title="Payments" count={d.payments.length} className="mb-5">{d.payments.map((x) => <PaymentRow key={x.id} x={x} />)}</Section> : null}
        {d.landed && d.landed.lines.length ? <Section title="Full cost of the goods" className="mb-5"><LandedTable x={d.landed} /></Section> : null}
      </Split>
    </>
  );
}
