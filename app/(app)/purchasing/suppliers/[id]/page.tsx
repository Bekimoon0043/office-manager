import { notFound } from 'next/navigation';
import { read } from '@/lib/core/queries';
import { SUPPLIER_KINDS, type SupplierDetail } from '@/lib/buying';
import { Action } from '@/components/action';
import { History } from '@/components/decision';
import { DocRef, text } from '@/components/engineering/shared';
import { supplierFields } from '@/components/buying/fields';
import { CaseRow, OrderRow, paper } from '@/components/buying/shared';
import { isId, List } from '@/components/stock/shared';
import { Badge, Facts, Notice, PageHeader, Section, Split, StateBadge } from '@/components/ui/display';
import { Decisions, StepPanel } from '@/components/buying/steps';

export const metadata = { title: 'Supplier' };

export default async function SupplierPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = isId(id) ? await read<SupplierDetail | null>('get_buy_supplier', { p_id: id }) : null;
  if (!d) notFound();
  const { supplier: s, can, payees } = d;
  const waiting = payees?.find((p) => p.state === 'review');
  const good = payees?.some((p) => p.state === 'verified');
  const step = waiting ? 'Another person checks the payment details.' : s.payee_hold ? 'Payments are stopped until new payment details are checked.' : payees && !good ? 'Payment details are missing. Nothing can be paid before they are checked.' : null;
  return (
    <>
      <div><PageHeader back={{ href: '/purchasing?view=suppliers', label: 'Suppliers' }} kicker={<><span className="num">{s.ref}</span> · {SUPPLIER_KINDS[s.kind]}</>} title={s.name} state={!s.is_active ? <Badge>Not used</Badge> : undefined} />
        {s.payee_hold ? <Notice tone="danger" title="Payments are stopped">{s.payee_hold}</Notice> : null}</div>
      <StepPanel text={step} reviews={[waiting?.review]} decide="Check the payment details with the supplier, on a number you already had." wait={step} mine={can.payee && !waiting && (!good || Boolean(s.payee_hold))}>
        {can.payee ? <Action label={good ? 'Record new payment details' : 'Record payment details'} variant={good && !s.payee_hold ? 'secondary' : 'primary'} operation="payee.submit" base={{ supplier_id: s.id }} description="Never copy new bank details from a message alone. Confirm them with a person you already know at the supplier." fields={[text('beneficiary', 'Name of the account holder', '', { required: true }), text('bank', 'Bank and branch', '', { required: true }), text('account', 'Account number', '', { required: true }), text('currency', 'Currency', '', { required: true }), text('confirmed_with', 'Confirmed with, how and when', '', { type: 'textarea', required: true }), paper('Letter or form of the supplier', { cls: 'FILE.C05', company: 'FILE.C05', required: true })]} /> : null}
        {can.edit ? <Action label="Edit" operation="supplier.save" base={{ supplier_id: s.id }} fields={await supplierFields(s)} /> : null}
      </StepPanel>
      <Split side={<>
        <Section title="Details" className="mb-5"><Facts items={[['Registered name', s.legal_name], ['Own language', s.original_name], ['Country', s.country], ['Contact', s.contact ? <span key="c" className="whitespace-pre-wrap">{s.contact}</span> : null], ['Supplies', s.products], ['Usual warranty', s.warranty_note], ['Same group as', s.related], ['Closed orders', d.record.closed], ['Late deliveries', `${d.record.late} of ${d.record.lines} order lines`]]} /></Section>
        <Section title="History" count={d.history.length}><History events={d.history} /></Section>
      </>}>
        <Decisions items={[{ a: waiting?.review }]} />
        {payees?.length ? <Section title="Payment details" count={payees.length} className="mb-5">{payees.map((p) => <div key={p.id} className="flex flex-wrap items-start justify-between gap-3 border-b border-rule px-4 py-3 text-sm"><div><p className="font-semibold">{p.beneficiary}</p><p className="num">{p.bank}, {p.account} ({p.currency})</p><p className="text-muted">Recorded by {p.created_by_name}. Confirmed with: {p.confirmed_with}</p><DocRef doc={p.document} files /></div><StateBadge kind="buy_check" state={p.state} /></div>)}</Section> : null}
        <Section title="Orders" count={d.orders.length} className="mb-5"><List rows={d.orders} empty="No order yet.">{(x) => <OrderRow key={x.id} x={x} />}</List></Section>
        {d.cases.length ? <Section title="Problems" count={d.cases.length} className="mb-5">{d.cases.map((x) => <CaseRow key={x.id} x={x} />)}</Section> : null}
      </Split>
    </>
  );
}
