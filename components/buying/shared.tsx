import Link from 'next/link';
import type { ReactNode } from 'react';
import { fmtDate, fmtDateTime, fmtMoney, fmtNumber } from '@/lib/format';
import { CASE_KINDS, MODES, PAYMENT_KINDS, REMEDIES, STEP_KINDS, TAX, type Budget, type BuyCase, type Invoice, type Landed, type Need, type Order, type Payment, type Round, type Settlement, type Shipment, type Step } from '@/lib/buying';
import { read } from '@/lib/session';
import { choose } from '@/lib/stock';
import type { Approval } from '@/lib/types';
import { Action, type FieldSpec, type Option } from '@/components/action';
import { GateList } from '@/components/decision';
import { Meters, RowBar } from '@/components/buying/meters';
import { DocRef, LINK, note, pick, text } from '@/components/engineering/shared';
import { day, number, qty, sentence } from '@/components/stock/shared';
import { Badge, Facts, Row, RowLink, Section, StateBadge } from '@/components/ui/display';
import { Table, Td, Th, Tr } from '@/components/ui/table';

export const choices = (kind: string, a?: string | null) => read<Option[]>('buying_choices', { p_kind: kind, p_a: a ?? null });
export const money = (n: number | string | null | undefined, currency?: string | null) => fmtMoney(n, currency);

/** Uploads one file and sends it as the cited paper. Papers with prices go to the cost folders of the project or the company. */
export const paper = (label: string, o: { project?: string | null; cls: string; company?: string; required?: boolean; help?: string; name?: string; target?: string }): FieldSpec => ({
  name: o.name ?? 'document_file', label, type: 'files', required: o.required, help: o.help, register: { target: o.target ?? 'document_id', fixedClass: o.project ? o.cls : o.company ?? 'FILE.C04', project_id: o.project ?? null, single: true },
});
export const amount = (label: string, currency?: string | null, v?: number | null, o: Partial<FieldSpec> = {}): FieldSpec => number('amount', currency ? `${label} (${currency})` : label, v, o);
export const YES: Option[] = [{ value: 'true', label: 'Yes' }];

const Late = ({ on, children }: { on: boolean; children: ReactNode }) => <span className={on ? 'num font-semibold text-danger' : 'num text-muted'}>{children}</span>;

export function NeedRow({ x, showProject = true }: { x: Need; showProject?: boolean }) {
  const f = x.figures;
  return <RowLink href={`/purchasing/requests/${x.request_id}`} emphasis={['to_buy', 'at_risk', 'returned'].includes(x.state)} refText={`${x.ref} · ${x.request_ref}`} title={`${x.description}, ${qty(x.quantity, x.unit)}`}
    meta={<>{['to_buy', 'at_risk', 'sourcing', 'ordered', 'covered'].includes(x.state) ? <span className="num">{Number(f.gap) > 0 ? <strong className="text-ink">{qty(f.gap, x.unit)} to buy</strong> : 'Nothing left to buy'}{Number(f.from_stock) ? `, ${qty(f.from_stock)} from stock` : ''}{Number(f.inbound) + Number(f.ordered) ? `, ${qty(Number(f.inbound) + Number(f.ordered))} coming or received` : ''}</span> : null}{Number(f.late_undecided) > 0 ? <span className="num font-semibold text-danger">{qty(f.late_undecided, x.unit)} come too late</span> : null}{showProject ? <span>{x.project ?? 'Company'}</span> : null}<span>{x.requester}</span>{x.priority === 'urgent' ? <span className="font-semibold text-danger">Urgent</span> : null}</>}
    right={<><StateBadge kind="buy_need" state={x.state} /><Late on={x.late}>Needed {fmtDate(x.needed_on)}</Late></>} />;
}
export function RoundRow({ x }: { x: Round }) {
  return <RowLink href={`/purchasing/rounds/${x.id}`} emphasis={x.late || x.state === 'returned'} refText={x.ref} title={x.title}
    meta={<><span>{x.project ?? 'Company'}</span><span className="num">{x.offers} {x.offers === 1 ? 'offer' : 'offers'}, {x.fewest ?? 0} of {x.needed} valid</span>{x.to_check ? <span className="font-semibold">{x.to_check} to check technically</span> : null}{x.missing ? <span className="font-semibold text-danger">Required supplier missing</span> : null}<span>With {x.accountant}</span></>}
    right={<><StateBadge kind="buy_round" state={x.state} />{x.state === 'open' ? <Late on={x.late}>Answers by {fmtDate(x.respond_by)}</Late> : null}</>} />;
}
export function OrderRow({ x, showProject = true }: { x: Order; showProject?: boolean }) {
  const running = !['closed', 'cancelled'].includes(x.state);
  return <RowLink href={`/purchasing/orders/${x.id}`} emphasis={x.late || x.state === 'held' || x.state === 'approved'} refText={x.po_no ?? x.ref} title={x.supplier}
    meta={<>{x.goods ? <span>{x.goods}</span> : null}{showProject ? <span>{x.project ?? 'Company'}</span> : null}<span>Buyer {x.buyer}</span></>}
    right={<><StateBadge kind="buy_order" state={x.state} />{x.total !== null ? <span className="num font-semibold">{money(x.total, x.currency)}</span> : null}{running ? x.done ? <Badge tone="ok">All accepted</Badge> : <Late on={x.late}>Expected {fmtDate(x.expected_on)}</Late> : null}</>} />;
}
export function ShipmentRow({ x }: { x: Shipment }) {
  return <RowLink href={`/purchasing/shipments/${x.id}`} emphasis={x.late} refText={`${x.ref} · ${MODES[x.mode]}`} title={x.title} meta={<><span>{x.origin} to {x.destination}</span>{x.goods ? <span>{x.goods}</span> : null}{x.papers_open ? <span className="font-semibold">{x.papers_open} {x.papers_open === 1 ? 'paper' : 'papers'} missing</span> : null}</>}
    right={<><StateBadge kind="buy_shipment" state={x.state} /><Late on={x.late}>{x.arrived_on ? `Arrived ${fmtDate(x.arrived_on)}` : `Expected ${fmtDate(x.forecast_on)}`}</Late></>} />;
}
export function PaymentRow({ x }: { x: Payment }) {
  const a = x.advance;
  return <RowLink href={`/purchasing/payments/${x.id}`} emphasis={['held', 'unclear', 'returned'].includes(x.state) || Boolean(a?.late)} refText={`${x.ref} · ${PAYMENT_KINDS[x.kind]}`} title={x.to ?? x.reason}
    meta={<><span>{x.reason}</span>{x.order ? <span className="num">{x.order}</span> : null}{x.step ? <span>{x.step}</span> : null}{a && a.state === 'open' ? <span className={a.late ? 'num font-semibold text-danger' : 'num'}>{money(a.balance, x.currency)} to settle by {fmtDate(a.settle_by)}</span> : null}{x.hold_reason ? <span className="font-semibold text-danger">{x.hold_reason}</span> : null}</>}
    right={<><StateBadge kind="buy_payment" state={x.state} /><span className="num font-semibold">{money(x.amount, x.currency)}</span></>} />;
}
export function CaseRow({ x }: { x: BuyCase }) {
  return <RowLink href={`/purchasing/cases/${x.id}`} emphasis={x.late} refText={`${x.ref} · ${CASE_KINDS[x.kind]}`} title={x.title} meta={<><span>{x.supplier}{x.order ? `, ${x.order}` : ''}</span><span>With {x.owner}</span>{x.remedy ? <span>{REMEDIES[x.remedy]}</span> : null}{x.amount ? <span className="num">{money(x.amount, x.currency)}</span> : null}</>}
    right={<><StateBadge kind="buy_case" state={x.state} />{x.state !== 'closed' ? <Late on={x.late}>Settle by {fmtDate(x.due_on)}</Late> : null}</>} />;
}
/** How much of the budget is ordered. */
export const BudgetMeter = ({ b }: { b: Budget }) => <Meters whole={Number(b.amount)} items={[{ label: 'Ordered of the approved budget', value: Number(b.exposure), text: `${money(b.exposure, b.currency)} of ${money(b.amount, b.currency)}` }]} />;
export function BudgetRow({ x }: { x: Budget }) {
  return <RowLink href={`/purchasing/budgets/${x.id}`} emphasis={Number(x.available) < 0} refText={x.ref} title={x.name} meta={<><span>{x.project ?? 'Company'}{x.package ? `, ${x.package}` : ''}</span><span className="num">{money(x.exposure, x.currency)} ordered of {money(x.amount, x.currency)}</span><RowBar value={Number(x.exposure)} whole={Number(x.amount)} /></>}
    right={<>{x.state === 'closed' ? <Badge>Closed</Badge> : null}<span className={`num font-semibold ${Number(x.available) < 0 ? 'text-danger' : ''}`}>{money(x.available, x.currency)}</span><span className="text-muted">left</span></>} />;
}

/** Budget, ordered, invoiced and what is left, always in one currency. */
export const budgetFacts = (b: Budget): Array<[string, ReactNode, boolean?]> => [['approved budget', money(b.amount, b.currency)], ['ordered in all', money(b.exposure, b.currency)], ['ordered, invoice not matched', money(b.open, b.currency)], ['left to order', money(b.available, b.currency), Number(b.available) < 0]];
/** Money inside a card; amounts are longer than counts, so the type is one step smaller. */
export function MoneyFigures({ items }: { items: Array<[string, ReactNode, boolean?]> }) {
  return (
    <dl className="grid grid-cols-1 gap-x-4 gap-y-3 border-b border-rule px-4 py-3 min-[360px]:grid-cols-2 sm:gap-x-6 sm:grid-cols-[repeat(auto-fit,minmax(8.5rem,1fr))]">
      {items.map(([label, n, bad]) => <div key={label} className="min-w-0"><dt className="text-sm text-muted">{sentence(label)}</dt><dd className={`num mt-0.5 text-lg leading-tight font-semibold break-words ${bad ? 'text-danger' : ''}`}>{n}</dd></div>)}
    </dl>
  );
}

/** What is asked, on which facts, and who decides. Shown next to the record itself. */
export function Decision({ a, children, id }: { a: Approval | null | undefined; children?: ReactNode; id?: string }) {
  if (!a) return null;
  return (
    <Section id={id} title={a.request.state === 'open' ? 'To decide' : 'Last decision'} className="mb-5">
      <Row><p className="text-base font-semibold">{a.request.title}</p>{asked(a)}</Row>
      <DecisionBody a={a} known>{children}</DecisionBody>
    </Section>
  );
}
const asked = (a: Approval) => <p className="num text-muted">{a.request.ref}, asked by {a.request.requested_by} on {fmtDateTime(a.request.requested_at)}</p>;
/** What is asked, what it is about and who decides. `known`: the name and the origin already stand above it. */
export function DecisionBody({ a, children, known }: { a: Approval; children?: ReactNode; known?: boolean }) {
  const facts = Object.entries(a.payload ?? {}).filter(([, v]) => v !== null && v !== '' && typeof v !== 'object').map(([k, v]): [string, ReactNode] => [k, <span key={k} className="whitespace-pre-wrap">{String(v)}</span>]);
  return <>{known ? null : <Row>{asked(a)}</Row>}{a.request.state === 'open' ? <Facts items={facts} /> : null}{children}<GateList approval={a} /></>;
}
export const mine = (a: Approval | null | undefined) => Boolean(a && a.request.state === 'open' && a.gates.some((g) => g.can_decide));

export function Steps({ rows, can, project, planned }: { rows: Step[]; can: boolean; project: string | null; planned?: string | null }) {
  return <>{rows.map((s) => (
    <Row key={s.id} className="flex flex-wrap items-start justify-between gap-3">
      <div className="min-w-0">
        <p className="font-semibold">{s.name} <span className="font-normal text-muted">{s.beside ? 'at the same time as the next step' : null}</span></p>
        <p className="num text-muted">{s.days} {s.working_days ? 'working ' : ''}{Number(s.days) === 1 ? 'day' : 'days'}{s.latest_start ? `, start by ${fmtDate(s.latest_start)}` : ''}{s.reported_quantity !== null ? `, ${fmtNumber(s.reported_quantity)} reported` : ''}{s.carrier_ref ? `, ${s.carrier_ref}` : ''}</p>
        {s.note ? <p>{s.note}</p> : null}<DocRef doc={s.document} files />
      </div>
      <div className="ml-auto flex flex-col items-end gap-2">
        {s.actual_on ? <Badge tone="ok">Done {fmtDate(s.actual_on)}</Badge> : s.float !== null && s.float < 0 ? <Badge tone="danger">{Math.abs(s.float)} {Math.abs(s.float) === 1 ? 'day' : 'days'} too late</Badge> : s.forecast_on ? <span className="num">Expected {fmtDate(s.forecast_on)}</span> : <span className="text-muted">No date yet</span>}
        {can && s.mine ? <Action size="sm" label="Report" operation="step.report" base={{ step_id: s.id }} title={s.name} description="Say what the supplier or carrier told you. A supplier's word is not a receipt: goods count after the store has received them."
          fields={[day('actual_on', 'Finished on', s.actual_on), day('forecast_on', 'New expected date', s.actual_on ? null : s.forecast_on), day('arrival_on', 'New arrival date of the goods', '', { help: 'If this changes when the goods arrive.' }), text('reported_quantity', 'Quantity reported ready', s.reported_quantity, { type: 'number' }), text('carrier_ref', 'Transport reference', s.carrier_ref), note('What changed', false), paper('Photo or document', { project, cls: 'FILE.A34' })]} /> : null}
      </div>
    </Row>
  ))}{planned ? <p className="px-4 py-3 text-sm text-muted">The latest start dates count back from {fmtDate(planned)}.</p> : null}</>;
}
export const stepRows = (names: Array<[string, string]>): FieldSpec => ({
  name: 'steps', label: 'Steps in order', type: 'rows', required: true, columns: [{ name: 'name', label: 'Step' }, { name: 'kind', label: 'Kind', options: choose(STEP_KINDS) }, { name: 'days', label: 'Days it takes' }, { name: 'planned_on', label: 'Planned finish (YYYY-MM-DD)', optional: true }, { name: 'beside', label: 'Runs at the same time as the next step', options: YES, optional: true }],
  defaultRows: names.map(([name, kind]) => ({ name, kind })),
});

export function LandedTable({ x }: { x: Landed }) {
  const kinds = [...new Set(x.lines.flatMap((l) => Object.keys(l.charges)))];
  const word: Record<string, string> = { freight: 'Freight', insurance: 'Insurance', assessment: 'Customs', clearance: 'Clearance', handling: 'Handling', inland: 'Inland', tax: 'Tax', other: 'Other' };
  return (
    <>
      <Table label="Cost of the goods delivered" minWidth="40rem" stickyFirst head={<><Th>Goods</Th><Th num>Price</Th>{kinds.map((k) => <Th key={k} num>{word[k]}</Th>)}<Th num>Total</Th><Th num>For one</Th></>}>
        {x.lines.map((l) => <Tr key={l.line_id}><Td>{l.what}, {qty(l.quantity, l.unit)}</Td><Td num>{fmtNumber(l.goods)}</Td>{kinds.map((k) => <Td key={k} num>{l.charges[k] ? fmtNumber(l.charges[k]) : '–'}</Td>)}<Td num className="font-semibold">{fmtNumber(l.total)}</Td><Td num>{l.per_unit !== null ? fmtNumber(l.per_unit) : '–'}</Td></Tr>)}
      </Table>
      <p className="px-4 py-3 text-sm"><span className="num font-semibold">{money(x.total, x.currency)}</span> <span className="text-muted">{x.provisional ? 'so far. Some charges are still estimates.' : 'in all.'}</span></p>
    </>
  );
}

export function InvoiceItem({ v, me, can, sources }: { v: Invoice; me: string; can: { money?: boolean; clear?: boolean }; sources?: Option[] }) {
  const open = Number(v.open);
  return (
    <Row>
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div className="min-w-0"><p className="font-semibold">Invoice {v.number} <span className="num font-normal text-muted">{v.ref}, {fmtDate(v.issued_on)}{v.due_on ? `, due ${fmtDate(v.due_on)}` : ''}</span></p>
          {v.lines.map((l, i) => <p key={i} className="num text-muted">{l.what}: {qty(l.quantity, l.unit)}, {money(l.amount, v.currency)}{v.state === 'matched' ? `, ${qty(l.matched_quantity, l.unit)} matched` : ''}</p>)}
          {v.charge ? <p className="text-muted">{v.charge}</p> : null}{v.applied.map((a, i) => <p key={i} className="num text-muted">{money(a.amount, v.currency)} settled with {a.source}</p>)}
          {v.duplicate_of ? <p className="font-semibold text-danger">It looks like invoice {v.duplicate_of.number} ({v.duplicate_of.ref}).</p> : null}{v.note ? <p>{v.note}</p> : null}<DocRef doc={v.document} files /></div>
        <div className="ml-auto flex flex-col items-end gap-1"><StateBadge kind="buy_check" state={v.state} /><span className="num font-semibold">{money(v.amount, v.currency)}</span>{v.state === 'matched' ? <span className="num text-muted">{open > 0 ? `${money(open, v.currency)} to pay` : 'Nothing left to pay'}</span> : null}</div>
      </div>
      <div className="mt-2 flex flex-wrap gap-2 empty:hidden">
        {can.money && (v.state === 'registered' || (v.state === 'matched' && Number(v.matched) < Number(v.amount))) ? <Action size="sm" label={v.state === 'matched' ? 'Match the rest' : 'Match with what was accepted'} operation="invoice.match" base={{ invoice_id: v.id }} confirm="Only accepted goods and agreed prices are matched. What does not match stays in dispute. A reviewer checks the result." /> : null}
        {v.state === 'held' && can.clear && v.created_by_id !== me ? <Action size="sm" variant="primary" label="Decide" title="Is it the same invoice?" operation="invoice.clear" base={{ invoice_id: v.id }} fields={[pick('decision', 'Result', [{ value: 'different', label: 'It is a different invoice' }, { value: 'duplicate', label: 'It is the same invoice again' }], { required: true }), note('How you know')]} /> : null}
        {can.money && v.state === 'matched' && open > 0 && sources?.length ? <Action size="sm" label="Settle with money already paid" operation="invoice.apply" base={{ invoice_id: v.id }} description="Uses an earlier deposit or a supplier credit. No new payment is made." fields={[pick('source', 'Payment or credit', sources, { required: true }), amount('Amount', v.currency)]} /> : null}
      </div>
    </Row>
  );
}

export async function SettlementItem({ s, showLink = true, canRepay }: { s: Settlement; showLink?: boolean; canRepay?: boolean }) {
  // an expense without an order, for example of an office visit, is charged to a budget line when it is checked
  const lines = s.can_check && s.kind === 'claim' && !s.order_id ? await choices('budget_lines') : null;
  return (
    <Row>
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div className="min-w-0"><p className="font-semibold">{s.kind === 'cash' ? 'Cash returned' : s.supplier ?? 'Expense'} <span className="num font-normal text-muted">{s.ref}, {fmtDate(s.spent_on)}</span></p>
          <p className="text-muted">{s.person}{s.receipt_no ? `, receipt ${s.receipt_no}` : ''}{s.line ? `, ${s.quantity ? `${qty(s.quantity, s.unit)} of ` : ''}${s.line}` : ''}{s.original ? '' : ', no original receipt'}</p>
          {s.note ? <p>{s.note}</p> : null}{s.decision_note ? <p>{s.decided_by}: {s.decision_note}</p> : null}<DocRef doc={s.document} files />
          {showLink ? <p>{s.payment_id ? <Link className={LINK} href={`/purchasing/payments/${s.payment_id}`}>Open the advance</Link> : s.order_id ? <Link className={LINK} href={`/purchasing/orders/${s.order_id}`}>Open {s.order}</Link> : null}</p> : null}</div>
        <div className="ml-auto flex flex-col items-end gap-1"><StateBadge kind="buy_check" state={s.state} /><span className="num font-semibold">{money(s.amount, s.currency)}</span>{s.kind === 'claim' && s.repaid ? <span className="text-muted">Repayment started</span> : null}</div>
      </div>
      <div className="mt-2 flex flex-wrap gap-2 empty:hidden">
        {s.can_check ? <Action size="sm" variant="primary" label="Check" title={s.kind === 'cash' ? 'Confirm the returned cash' : 'Check this expense'} operation="advance.check" base={{ settlement_id: s.id }} description={s.kind === 'cash' ? 'Confirm only what you counted or see in the bank.' : 'Compare the receipt with the order and with what was accepted.'} fields={[pick('outcome', 'Result', [{ value: 'verified', label: 'Correct' }, { value: 'disputed', label: 'I have a question' }, { value: 'refused', label: 'Refuse it' }], { required: true }), ...(lines ? [pick('budget_id', 'Budget line', lines, { showIf: { field: 'outcome', equals: 'verified' }, help: 'Needed when it is correct.' })] : []), note('Note', false, 'note', 'Needed for a question or a refusal.')]} /> : null}
        {canRepay && s.kind === 'claim' && s.state === 'verified' && !s.repaid ? <Action size="sm" variant="primary" label="Ask to repay" operation="payment.submit" base={{ settlement_id: s.id }} redirectTo="/purchasing/payments/{payment_id}" confirm={`Finance decides about ${money(s.amount, s.currency)} for ${s.person}.`} /> : null}
      </div>
    </Row>
  );
}

/** Lines of a request that offers can be asked for, and how. */
export async function roundFields(o: { project: string | null; needs?: Option[]; picked?: string[]; title?: string; budgetCurrency?: string; from?: import('@/lib/buying').Instruction | null; today?: string }): Promise<FieldSpec[]> {
  const { EXCEPTIONS, RULES } = await import('@/lib/buying');
  const [suppliers, accountants, people] = await Promise.all([choices('suppliers'), choices('accountants', o.project), choices('people')]);
  const i = o.from;
  return [
    ...(o.needs ? [text('title', 'Title', o.title ?? '', { required: true }), { name: 'need_ids', label: 'What to ask for', type: 'multiselect', required: true, options: o.needs, defaultValue: o.picked ?? [] } as FieldSpec] : []),
    number('min_offers', 'Valid offers needed for each line', i?.min_offers ?? 3, { help: 'Offers from different companies. Companies of one group count once.' }),
    { name: 'suppliers', label: 'Suppliers', type: 'rows', help: 'Leave it empty if the accountant may choose.', columns: [{ name: 'supplier_id', label: 'Supplier', options: suppliers, optional: true }, { name: 'rule', label: 'Rule', options: choose(RULES), optional: true }], defaultRows: i?.suppliers.length ? i.suppliers.map((s) => ({ supplier_id: s.supplier_id, rule: s.rule })) : undefined },
    pick('exception_kind', 'Reason for fewer offers', choose(EXCEPTIONS), { help: 'Needed when one offer is enough, or when a required supplier is excused.', defaultValue: i?.exception_kind ?? '' }), text('exception_reason', 'Explain the reason', i?.exception_reason, { type: 'textarea' }), { ...day('review_on', 'Review the emergency on', i?.review_on), showIf: { field: 'exception_kind', equals: 'emergency' }, required: true },
    text('currency', 'Compare in currency', i?.currency ?? o.budgetCurrency ?? 'ETB', { required: true, help: 'The currency of the budget line, for example ETB.' }), pick('tax_basis', 'Tax', choose({ included: TAX.included, excluded: TAX.excluded }), { required: true, defaultValue: i?.tax_basis ?? 'included' }),
    { name: 'rates', label: 'Exchange rates for other currencies', type: 'rows', columns: [{ name: 'currency', label: 'Currency, for example CNY', optional: true }, { name: 'rate', label: 'Rate for one unit', optional: true }, { name: 'on', label: 'Date of the rate (YYYY-MM-DD)', optional: true }, { name: 'source', label: 'Source, for example the bank', optional: true }], defaultRows: i?.rates.length ? i.rates.map((r) => ({ currency: r.currency, rate: String(r.rate), on: r.on, source: r.source })) : undefined },
    text('delivery_point', 'Compare the price delivered to', i?.delivery_point, { required: true }), text('budget_basis', 'Basis of the budget', i?.budget_basis, { required: true, help: 'For example the approved cost plan.' }), day('respond_by', 'Answers by', i?.respond_by, { required: true }), day('compare_by', 'Compare by', i?.compare_by),
    pick('accountant_id', 'Accountant', accountants, { required: true, defaultValue: i?.accountant_id ?? (accountants.length === 1 ? accountants[0].value : '') }), pick('backup_id', 'Backup', accountants, { defaultValue: i?.backup_id ?? '' }), pick('escalate_to', 'Who hears about delays', people, { defaultValue: i?.escalate_to ?? '' }),
    { name: 'partial_ok', label: 'Different suppliers may win different lines', type: 'checkbox', defaultValue: i?.partial_ok ?? false }, { name: 'alternatives_ok', label: 'Other models may be offered', type: 'checkbox', defaultValue: i?.alternatives_ok ?? false, help: 'Each one still needs its own technical decision.' }, text('terms', 'Terms the supplier must know', i?.terms, { type: 'textarea' }),
  ];
}

/** One line of a purchase request. */
export async function lineFields(o: { project: string | null; line?: import('@/lib/buying').NeedLine; money?: boolean }): Promise<FieldSpec[]> {
  const { PRIORITIES } = await import('@/lib/buying');
  const n = o.line;
  const [items, budgets, packages] = await Promise.all([choices('items'), choices('budgets', o.project), o.project ? choices('packages', o.project) : Promise.resolve<Option[]>([])]);
  return [
    pick('item_id', 'Item', items, { help: 'From the item list. Leave it empty for a service or something new.', defaultValue: n?.item_id ?? '' }), { ...pick('kind', 'Kind', [{ value: 'goods', label: 'Goods' }, { value: 'service', label: 'Service' }], { defaultValue: n?.kind ?? 'goods' }), showIf: { field: 'item_id', equals: '' } },
    text('description', 'Name', n && !n.item_id ? n.description : '', { help: 'Needed when no item is chosen.', showIf: { field: 'item_id', equals: '' } }), text('specification', 'Specification', n?.specification, { type: 'textarea', help: 'Leave it empty to use the text of the item list.' }), { ...text('unit', 'Unit', n?.unit, { help: 'For example piece, set or visit.' }), showIf: { field: 'item_id', equals: '' } },
    number('quantity', 'Quantity needed in all', n?.quantity ?? null, { help: 'The full need. What is in stock is taken off later.' }), day('needed_on', 'Needed on site', n?.needed_on, { required: true }), ...(o.project ? [pick('package_id', 'Work package', packages, { defaultValue: n?.package_id ?? '' })] : []), pick('budget_id', 'Budget line', budgets, { defaultValue: n?.budget_id ?? '', help: budgets.length ? undefined : 'No budget line is open here. The financial approver opens one.' }),
    pick('priority', 'Priority', choose(PRIORITIES), { required: true, defaultValue: n?.priority ?? 'normal' }), text('delay_effect', 'What stops if it is late', n?.delay_effect),
    { name: 'technical', label: 'It needs a technical check', type: 'checkbox', defaultValue: n?.technical ?? true, help: 'A technical item of the list is always checked.' }, { ...text('routine_reason', 'Why no technical check is needed', n?.routine_reason), showIf: { field: 'technical', equals: false } },
    paper('Drawing or data sheet', { project: o.project, cls: 'FILE.A29', company: 'FILE.C08' }), ...(o.project ? [text('boq_ref', 'Line of the bill of quantities', n?.boq_ref), text('boq_quantity', 'Quantity in the bill of quantities', n?.boq_quantity, { type: 'number' }), text('beyond_reason', 'Why more than the bill allows', n?.beyond_reason)] : []),
    text('suggested', 'Suggested supplier', n?.suggested), text('sole_reason', 'Why only this source', n?.sole_reason), text('est_amount', 'Estimated cost', n?.est_amount, { type: 'number', help: 'Leave it empty if you do not know.' }), text('est_currency', 'Currency of the estimate', n?.est_currency), text('overlap_reason', 'Why it is needed again', n?.overlap_reason, { help: 'Only when the same item was already asked for in this project.' }),
  ];
}

export async function requestFields(projects: Option[], fixed?: string | null): Promise<FieldSpec[]> {
  return [text('title', 'Title', '', { required: true }), text('purpose', 'What it is for', '', { type: 'textarea', required: true }), ...(fixed === undefined ? [pick('project_id', 'Project', projects, { help: 'Leave it empty for the office or the company.' })] : [])];
}

export const creditFields = (currency: string, project: string | null): FieldSpec[] => [
  pick('kind', 'Kind', [{ value: 'credit', label: 'Credit note, lowers what we owe' }, { value: 'refund', label: 'Money that came back' }], { required: true }), amount('Amount', currency), text('reference', 'Number of the credit note or bank reference', '', { required: true }), day('dated_on', 'Date', '', { required: true }), paper('Credit note or bank record', { project, cls: 'FILE.A32', required: true }),
];
