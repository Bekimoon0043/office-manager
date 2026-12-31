import type { Metadata } from 'next';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDate, fmtMoney, fmtNumber } from '@/lib/format';
import { read } from '@/lib/core/queries';
import type { Customer, Entitlement } from '@/lib/growth/types';
import { Buttons, Do, RequestLink } from '@/components/growth/shared';
import { CustomerButton, ReportItem } from '@/components/growth/products';
import { person } from '@/components/contracts/shared';
import { History } from '@/components/decision';
import { DocRef, LINK, note, pick, text } from '@/components/engineering/shared';
import { List, day, isId, number } from '@/components/stock/shared';
import { Meters } from '@/components/buying/meters';
import { Badge, Empty, Facts, NextStep, PageHeader, Row, Section, Split, StateBadge } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Customer' };

export default async function CustomerPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const c = isId(id) ? await read<Customer | null>('get_customer', { p_id: id }) : null;
  if (!c) notFound();
  const { can } = c, base = { customer_id: c.id }, live = c.entitlements.filter((e) => e.state === 'active'), ask = c.reports.find((r) => r.state === 'open'), renew = live.find((e) => e.renewal && !e.renewal.outcome), bill = c.bills.find((b) => b.can_check);
  return (
    <>
      <PageHeader back={{ href: '/products?view=customers', label: 'Customers' }} kicker={<><span className="num">{c.ref}</span> · Customer</>} title={c.name} state={<StateBadge kind="cu_customer" state={c.state} />} actions={<>
        {can.work ? <Do op="customer.entitle" base={base} variant="primary" label="Ask for seats" title="Ask for seats" description="An authorized lead decides. Seats start after that." fields={[pick('plan_id', 'Plan', c.plans, { required: true }), number('seats', 'Seats'), day('starts_on', 'From', undefined, { required: true }), day('ends_on', 'Until', undefined, { required: true }), pick('replaces_id', 'Replaces', live.map((e) => ({ value: e.id, label: `${e.product}, ${e.seats} seats until ${fmtDate(e.ends_on)}` })))]} /> : null}
        {can.edit ? <CustomerButton documents={c.documents} people={c.people} c={c} /> : null}
        {can.leave ? <Do op="customer.exit" base={base} label="End the agreement" title="End the agreement" fields={[day('exit_on', 'Last day', c.ends_on, { required: true }), note('Why, and what the customer gets back')]} /> : null}</>} />
      {c.state === 'checking' ? <NextStep mine={can.verify} text="Another person must check that this organization and its agreement are real." holder={can.verify ? null : 'a colleague'}>{can.verify ? <Do op="customer.verify" base={base} variant="primary" label="Confirm the check" title="Confirm the check" fields={[note('What you compared')]} /> : null}</NextStep>
        : c.state === 'leaving' ? <NextStep mine={can.close} holder={can.close ? null : 'management'} text={c.exit_blocks.length ? c.exit_blocks[0] : `Everything is settled. The last day is ${fmtDate(c.exit_on)}.`}>{can.close ? <Do op="customer.exit" base={base} variant="primary" label="Close the customer" title="Close the customer" disabledReason={c.exit_blocks[0] ?? null} fields={[note('What was handed over')]} /> : null}</NextStep>
        : ask ? <NextStep text={`They wait for an answer: ${ask.summary}`} holder={ask.owner_name}><a className={LINK} href="#cases">Open the case</a></NextStep>
        : renew ? <NextStep text={`The agreement for ${renew.product} ends on ${fmtDate(renew.ends_on)}. Agree on the renewal.`} holder={renew.renewal?.owner_name}><a className={LINK} href={`#${renew.id}`}>Open it</a></NextStep>
        : bill ? <NextStep mine text={`Compare invoice ${bill.invoice_ref} with its source.`}><a className={LINK} href="#invoices">Open the invoices</a></NextStep>
        : <NextStep idle text={c.state === 'closed' ? 'Closed. The records stay readable.' : 'Nothing waits for this customer.'} />}
      <Split sideLabel="This customer" side={<>
        <Section title="Details"><Facts items={[['Agreement', <span key="a">{c.agreement_ref} <DocRef doc={c.document} /></span>], ['Valid', <span key="v" className="num">{fmtDate(c.starts_on)}{c.ends_on ? ` to ${fmtDate(c.ends_on)}` : ''}</span>], ['Answers for them', c.owner_name], ['Also works with them', c.assigned_names.join(', ')], ['Checked by', c.verified_by_name], ['Check', c.verified_note], ['Last day', c.exit_on ? fmtDate(c.exit_on) : null], ['Reason', c.exit_note]]} /></Section>
        <Section title="Contacts" count={c.contacts.length}>{c.contacts.map((x, i) => <Row key={i}><p className="font-semibold">{x.name}</p><p className="text-muted">{[x.role, x.route].filter(Boolean).join(', ')}</p></Row>)}</Section>
        <Section title="History"><History events={c.history} /></Section></>}>
        <Section title="Seats" count={live.length}><List rows={c.entitlements} empty="No seats are agreed.">{(e) => <Seats key={e.id} e={e} can={can.work} documents={c.documents} />}</List></Section>
        <Section id="cases" title="Cases" count={c.reports.filter((r) => r.state === 'open').length}><List rows={c.reports} keep={5} empty="They reported no problem.">{(r) => <ReportItem key={r.id} r={r} title={<Link className={LINK} href={`/products/incidents/${r.incident_id}`}>{r.incident}</Link>} />}</List></Section>
        <Section id="invoices" title="Invoices" count={c.bills.length} action={can.bill ? <Do op="customer.bill" size="sm" base={base} label="Record an invoice" title="Record an invoice" description="The invoice itself is made in the accounting system. This keeps its reference." fields={[text('invoice_ref', 'Invoice number', '', { required: true }), text('period', 'Period', '', { required: true }), pick('entitlement_id', 'For', c.entitlements.map((e) => ({ value: e.id, label: `${e.product}, ${e.plan}` }))), number('quantity', 'Quantity'), number('amount', 'Amount'), text('currency', 'Currency', 'ETB', { required: true }), text('adjustment', 'Correction', '', { type: 'number' }), text('adjustment_note', 'Reason of the correction'), day('due_on', 'Due', undefined, { required: true }), text('due_basis', 'Clause that sets the due date', '', { required: true })]} /> : null}>
          {c.bills.length ? c.bills.map((b) => { const left = Number(b.amount) + Number(b.adjustment) - Number(b.received); return <Row key={b.id} emphasis={b.can_check}><div className="flex flex-wrap justify-between gap-2"><p className="font-semibold">{b.invoice_ref}, {b.period}: <span className="num">{fmtMoney(Number(b.amount) + Number(b.adjustment), b.currency)}</span></p><Badge tone={left <= 0 ? 'ok' : 'warn'}>{left <= 0 ? 'Paid' : `${fmtMoney(left, b.currency)} open`}</Badge></div><p className="num text-muted">Due {fmtDate(b.due_on)}, {b.due_basis}. {b.checked_at ? `Checked by ${b.checked_by_name}` : 'Not checked by Finance yet'}</p>{b.adjustment_note ? <p>Correction {fmtNumber(b.adjustment)}: {b.adjustment_note}</p> : null}{b.receipts.map((x) => <p key={x.id} className="num text-muted">{fmtDate(x.received_on)}: {fmtMoney(x.amount, b.currency)}, {x.reference}</p>)}
            <Buttons>{b.can_check ? <Do op="customer.bill" size="sm" variant="primary" base={{ billing_id: b.id }} label="It matches its source" confirm="Confirm that this invoice matches the accounting record and the agreement?" /> : null}{b.can_receive && left > 0 ? <Do op="customer.bill" size="sm" base={{ billing_id: b.id }} label="Record a receipt" title="Record a receipt" fields={[number('received', 'Amount', left), day('received_on', 'Received on', undefined, { required: true }), text('reference', 'Bank reference', '', { required: true })]} /> : null}</Buttons></Row>; }) : <Empty>No invoice is recorded.</Empty>}</Section>
      </Split>
    </>
  );
}

function Seats({ e, can, documents }: { e: Entitlement; can: boolean; documents: Customer['documents'] }) {
  const n = e.renewal, wait = n && !n.outcome;
  return (
    <div id={e.id}><Row emphasis={Boolean(e.request_id) || Boolean(wait)}>
      <div className="flex flex-wrap justify-between gap-2"><p className="font-semibold">{e.product}, {e.plan} <span className="font-normal text-muted">revision {e.plan_revision}</span></p><StateBadge kind="cu_grant" state={e.state} /></div>
      <p className="num text-muted">{e.ref}, {fmtDate(e.starts_on)} to {fmtDate(e.ends_on)}{e.over && e.state === 'active' ? <strong className="text-danger"> Over. Works until {fmtDate(e.grace_until)}</strong> : ''}</p><RequestLink id={e.request_id} />
      {e.state === 'active' ? <Meters whole={e.seats} items={[{ label: 'Seats in use', value: e.used, text: `${e.used} of ${e.seats}` }]} /> : null}
      {e.seats_list.length ? <ul className="mt-2">{e.seats_list.map((s) => <li key={s.id} className="flex flex-wrap items-center gap-2 py-1"><span className="min-w-0 flex-1">{s.holder}{s.end_reason ? <span className="text-muted"> ({s.end_reason})</span> : null}</span><StateBadge kind="cu_seat" state={s.state} />{can && ['active', 'pending'].includes(s.state) ? <Do op="customer.release" size="sm" variant="quiet" base={{ seat_id: s.id }} label="Free it" title={`Free the seat of ${s.holder}`} fields={[note('Why', true, 'reason'), text('holder', 'Give it to')]} /> : null}</li>)}</ul> : null}
      {n ? <p className="mt-1">Renewal, {n.owner_name}: {n.outcome ? (n.outcome === 'renewed' ? `renewed until ${fmtDate(n.new_end)}` : 'not renewed') : n.proposal ?? 'no proposal yet'}{n.note ? `. ${n.note}` : ''}</p> : null}
      {can && e.state === 'active' ? <Buttons><Do op="customer.seat" size="sm" base={{ entitlement_id: e.id }} label="Give a seat" title="Give a seat" description="One person or computer has one seat." fields={[text('holder', 'Person or computer', '', { required: true, help: 'A name they are known by. No password.' })]} />
        <Do op="customer.renew" kit="renew" size="sm" base={{ entitlement_id: e.id }} label="Propose a renewal" title="Propose a renewal" fields={[note('Proposal', true, 'proposal'), person('owner_id', 'Who follows it up', null, { required: false })]} />
        <Do op="customer.renew" size="sm" base={{ entitlement_id: e.id }} label="Record the outcome" title="Outcome of the renewal" fields={[pick('outcome', 'Outcome', [{ value: 'renewed', label: 'Renewed' }, { value: 'not_renewed', label: 'Not renewed' }], { required: true }), { ...day('new_end', 'New end', undefined, { required: true }), showIf: { field: 'outcome', equals: 'renewed' } }, { ...pick('document_id', 'Confirmed renewal', documents, { required: true, help: 'File it in Documents first.' }), showIf: { field: 'outcome', equals: 'renewed' } }, note('Note')]} /></Buttons> : null}
    </Row></div>
  );
}
