import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDate } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { CASE_KINDS, REMEDIES, type CaseDetail } from '@/lib/buying';
import { choose } from '@/lib/stock';
import { Action } from '@/components/action';
import { History } from '@/components/decision';
import { DocRef, LINK, note, pick, text } from '@/components/engineering/shared';
import { creditFields, Decision, money, paper } from '@/components/buying/shared';
import { day, isId, qty } from '@/components/stock/shared';
import { Badge, Facts, PageHeader, Section, Split, StateBadge } from '@/components/ui/display';
import { Decisions, StepPanel } from '@/components/buying/steps';
import { Journey } from '@/components/buying/journey';

export const metadata = { title: 'Supplier problem' };

export default async function CasePage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = isId(id) ? await read<CaseDetail | null>('get_buy_case', { p_id: id }) : null;
  if (!d) notFound();
  const { case: c, can } = d;
  const t = c.totals;
  const project = d.case.project_id ?? null;
  const step = ({ open: can.settle ? 'Agree with the supplier how this is settled, then record it.' : `${c.owner} settles this with the supplier.`, review: 'The proposed settlement is being decided.', agreed: can.close ? 'Close it when what was agreed has really happened.' : 'Agreed. It closes when it has really happened.', closed: 'This problem is settled.' } as Record<string, string>)[c.state];
  return (
    <>
      <PageHeader back={{ href: '/purchasing', label: 'Purchasing' }} kicker={<><span className="num">{c.ref}</span> · {CASE_KINDS[c.kind]} · {c.supplier}</>} title={c.title} state={<><StateBadge kind="buy_case" state={c.state} />{c.late ? <Badge tone="danger">Overdue</Badge> : null}</>} />
      <Journey kind="buy_case" state={c.state} history={d.history} />
      <StepPanel text={step} reviews={[d.review]} decide="Decide on the proposed settlement." wait={c.state === 'review' ? step : null} idle={c.state === 'closed'} mine={(c.state === 'open' && can.settle) || (c.state === 'agreed' && can.close)}>
        {can.settle ? <Action label={c.state === 'agreed' ? 'Change the settlement' : 'Record the settlement'} variant={c.state === 'open' ? 'primary' : 'secondary'} operation="claim.propose" base={{ case_id: c.id }} description="Accepting goods as they are, money back, and “nothing is due” need a decision first." fields={[pick('remedy', 'How it is settled', choose(Object.fromEntries(Object.entries(REMEDIES).filter(([k]) => k !== 'cancellation'))), { required: true, help: 'To give up units that will not come, stop that part on the order page.' }), note('What was agreed'), text('amount', `Amount (${c.currency})`, '', { type: 'number', help: 'Needed for a credit or refund.' }), { name: 'extra_cost', label: 'It costs the company more', type: 'checkbox' }, text('next_contact', 'Next contact', c.next_contact), day('due_on', 'Settle by', c.due_on), paper('Answer of the supplier', { project, cls: 'FILE.A32', required: true })]} /> : null}
        {can.close ? <Action label="Close" variant={c.state === 'agreed' ? 'primary' : 'secondary'} operation="claim.close" base={{ case_id: c.id }} fields={[note('How it ended')]} /> : null}
        {can.credit ? <Action label="Record a credit or refund" operation="credit.save" base={{ order_id: c.order_id, case_id: c.id }} description="A reviewer confirms it before it counts." fields={creditFields(c.currency, project)} /> : null}
      </StepPanel>
      <Split side={
        <Section title="History" count={d.history.length}><History events={d.history} /></Section>
      }>
        <Decisions items={[{ a: d.review }]} />
        <Section title="Details" className="mb-5"><Facts items={[['Order', c.order_open ? <Link key="o" className={LINK} href={`/purchasing/orders/${c.order_id}`}>{c.order}</Link> : c.order], ['Goods', c.line ? `${c.quantity ? `${qty(c.quantity, c.unit)} of ` : ''}${c.line}` : null], ['Shipment', c.shipment ? <Link key="s" className={LINK} href={`/purchasing/shipments/${c.shipment.id}`}>{c.shipment.ref}</Link> : null], ['Responsible', c.owner], ['Settle by', fmtDate(c.due_on)], ['Next contact', c.next_contact], ['Settlement', c.remedy ? `${REMEDIES[c.remedy]}: ${c.remedy_note ?? ''}` : null], ['Amount', c.amount ? money(c.amount, c.currency) : null], ['The supplier owes', d.owed ? money(d.owed, c.currency) : null], ['Document', c.document ? <DocRef key="d" doc={c.document} files /> : null], ['Opened by', c.opened_by_name ?? 'The system'], ['Result', c.resolution], ['Closed by', c.closed_by_name],
          ['Delivery', t ? <span key="t" className="num">{qty(t.arrived)} arrived, {qty(t.accepted)} accepted, {qty(t.returned)} returned of {qty(t.ordered, c.unit)}{c.supply_open && c.supply_id ? <> <Link className={LINK} href={`/stock/supplies/${c.supply_id}`}>Open the delivery</Link></> : null}</span> : null]]} /></Section>
        {d.credits.length ? <Section title="Credits and refunds" count={d.credits.length} className="mb-5">{d.credits.map((k) => <p key={k.ref} className="flex flex-wrap items-start justify-between gap-3 border-b border-rule px-4 py-3 text-sm"><span>{k.kind === 'credit' ? 'Credit' : 'Refund'} {k.reference} <span className="num text-muted">{k.ref}</span></span><span className="flex gap-2"><span className="num font-semibold">{money(k.amount, k.currency)}</span><StateBadge kind="buy_check" state={k.state} /></span></p>)}</Section> : null}
        <Decision a={d.review?.request.state === 'open' ? null : d.review} />
      </Split>
    </>
  );
}
