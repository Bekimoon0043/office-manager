import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDate } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { EXPENSES, METHODS, PAYMENT_KINDS, type PaymentDetail } from '@/lib/buying';
import { choose } from '@/lib/stock';
import { Action, type FieldSpec } from '@/components/action';
import { History } from '@/components/decision';
import { DocRef, LINK, note, pick, text } from '@/components/engineering/shared';
import { amount, Decision, mine, money, MoneyFigures, paper, SettlementItem } from '@/components/buying/shared';
import { day, isId } from '@/components/stock/shared';
import { Badge, Facts, Notice, PageHeader, Section, Split, StateBadge } from '@/components/ui/display';
import { Decisions, StepPanel } from '@/components/buying/steps';
import { Journey } from '@/components/buying/journey';

export const metadata = { title: 'Payment' };

export default async function PaymentPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = isId(id) ? await read<PaymentDetail | null>('get_buy_payment', { p_id: id }) : null;
  if (!d) notFound();
  const { payment: p, can, advance: a, payee } = d;
  const check = d.settlements.some((s) => s.can_check);
  const step = check ? 'Check the expenses that were reported.' : ({
    review: 'Finance decides on this payment.', returned: 'Correct it and ask again, or cancel it.', approved: can.record ? 'Pay it at the bank, then record the bank reference here.' : 'Approved. Accounting pays it.', held: 'Stopped. Solve the reason, then ask again.', unclear: 'The bank result is not known. Do not pay again before it is.', reported: 'A reviewer compares it with the bank.', cancelled: 'This payment was cancelled.',
    paid: a && a.state === 'open' ? (can.settle ? 'Report every expense with its receipt, and return what is left.' : `${a.holder} still has to settle ${money(a.balance, p.currency)}.`) : 'Paid and checked.' } as Record<string, string>)[p.state];
  const cls = { project: p.project_id, cls: 'FILE.A32' };
  const spend: FieldSpec[] = [amount('Amount', p.currency), day('spent_on', 'Paid on', '', { required: true }), text('supplier', 'Who was paid', '', { required: true }), text('receipt_no', 'Receipt number', '', { required: true }), pick('method', 'How', choose(METHODS), { required: true, defaultValue: 'cash' }),
    pick('category', 'What for', choose(d.lines.length ? EXPENSES : Object.fromEntries(Object.entries(EXPENSES).filter(([k]) => k !== 'goods'))), { required: true, defaultValue: d.lines.length ? 'goods' : 'fee' }), ...(d.lines.length ? [{ ...pick('line_id', 'Order line', d.lines, { required: true }), showIf: { field: 'category', equals: 'goods' } }, { ...text('quantity', 'Quantity bought', '', { type: 'number', required: true }), showIf: { field: 'category', equals: 'goods' } }] : []),
    paper('Receipt', { ...cls, required: true }), { name: 'original', label: 'I have the original receipt', type: 'checkbox', defaultValue: true }, note('Note', false, 'note', 'Needed when the original is missing.')];
  return (
    <>
      <div><PageHeader back={{ href: '/purchasing?view=money', label: 'Payments and budgets' }} kicker={<><span className="num">{p.ref}</span> · {PAYMENT_KINDS[p.kind]}</>} title={`${money(p.amount, p.currency)} to ${p.to ?? 'nobody named'}`} state={<StateBadge kind="buy_payment" state={p.state} />} />
        {p.hold_reason ? <Notice tone="danger" title={p.state === 'unclear' ? 'Bank result unclear' : 'Stopped'}>{p.hold_reason}</Notice> : null}</div>
      <Journey kind="buy_payment" state={p.state} history={d.history} />
      <StepPanel text={step} reviews={[d.review, d.check]} decide={mine(d.review) ? 'Decide on this payment.' : 'Compare the payment with the bank and confirm it.'} wait={['review', 'reported'].includes(p.state) ? step : null} idle={!check && (p.state === 'cancelled' || (p.state === 'paid' && !(a && a.state === 'open')))}
        mine={check || can.record || can.again || can.settle} to={check && { href: '#expenses', label: 'Go to the expenses' }}>
        {can.record ? <Action label="Record the payment" variant="primary" operation="payment.record" base={{ payment_id: p.id }} description="Record it only after the bank carried it out." fields={[day('paid_on', 'Paid on', '', { required: true }), text('bank_ref', 'Bank reference', '', { required: true }), amount('Amount that left the account', p.currency), text('fee', `Bank fee (${p.currency})`, '', { type: 'number' }), paper('Bank record', { ...cls, required: true })]} /> : null}
        {can.settle ? <Action label="Report an expense" variant="primary" operation="advance.spend" base={{ advance_id: a!.id }} fields={spend} /> : null}
        {can.settle && Number(a!.balance) > 0 ? <Action label="Return cash" variant="primary" operation="advance.return" base={{ advance_id: a!.id }} description="Another person confirms that the money arrived." fields={[amount('Amount returned', p.currency), day('spent_on', 'Returned on', '', { required: true }), text('receipt_no', 'Cash receipt or deposit number', '', { required: true }), paper('Cash receipt or deposit slip', { ...cls, required: true })]} /> : null}
        {can.again ? <Action label="Ask again" variant="primary" operation="payment.submit" base={{ payment_id: p.id }} fields={[...(['supplier', 'charge'].includes(p.kind) ? [amount('Amount', p.currency, p.amount)] : []), text('reason', 'Reason', p.reason, { type: 'textarea', required: true }), paper('Document', cls)]} /> : null}
        {can.unclear ? <Action label="The bank result is unclear" operation="payment.unclear" base={{ payment_id: p.id }} description="Use it when you do not know if the bank paid. Nobody can pay it a second time until this is solved." fields={[note('What happened')]} /> : null}
        {can.cancel ? <Action label="Cancel" variant="danger" operation="payment.cancel" base={{ payment_id: p.id }} title="Cancel this payment" fields={[note('Reason', true, 'reason'), ...(p.state === 'unclear' ? [paper('Proof that the bank did not pay', { ...cls, required: true })] : [])]} /> : null}
      </StepPanel>
      <Split side={
        <Section title="History" count={d.history.length}><History events={d.history} /></Section>
      }>
        <Decisions items={[{ a: d.review }, { a: d.check }]} />
        <Section title="Details" className="mb-5"><Facts items={[['Reason', p.reason], ['Order', p.order ? p.order_open ? <Link key="o" className={LINK} href={`/purchasing/orders/${p.order_id}`}>{p.order}</Link> : p.order : null], ['Payment step', p.step], ['Invoice', p.invoice], ['Shipment charge', p.charge ? <Link key="s" className={LINK} href={`/purchasing/shipments/${p.shipment_id}`}>{p.charge}</Link> : null], ['Project', p.project ?? 'Company'], ['Asked by', p.created_by_name], ['Document', p.document ? <DocRef key="d" doc={p.document} files /> : null],
          ['Pay to', payee ? <span key="y"><span className="num">{payee.beneficiary}, {payee.bank}, {payee.account} ({payee.currency})</span> {payee.state !== 'verified' ? <Badge tone="danger">No longer valid</Badge> : <Badge tone="ok">Checked</Badge>}</span> : null], ['Paid on', p.paid_on ? fmtDate(p.paid_on) : null], ['Bank reference', p.bank_ref], ['Bank fee', p.fee ? money(p.fee, p.currency) : null], ['Recorded by', p.reported_by_name], ['Bank record', p.proof ? <DocRef key="b" doc={p.proof} files /> : null], ['Not yet used for an invoice', Number(p.unused) > 0 ? money(p.unused, p.currency) : null]]} /></Section>
        {a ? <Section id="expenses" title={`Advance ${a.ref}`} className="mb-5"><MoneyFigures items={[['received', money(a.amount, a.currency)], ['reported, not checked', money(a.waiting, a.currency)], ['still to settle', money(a.balance, a.currency), Boolean(p.advance?.late)], ['settle by', fmtDate(a.settle_by), Boolean(p.advance?.late)]]} />{d.settlements.map((s) => <SettlementItem key={s.id} s={s} showLink={false} />)}</Section>
          : d.settlements.length ? <Section id="expenses" title="Expense" className="mb-5">{d.settlements.map((s) => <SettlementItem key={s.id} s={s} showLink={false} />)}</Section> : null}
        <Decision a={d.review?.request.state === 'open' ? null : d.review} />
      </Split>
    </>
  );
}
