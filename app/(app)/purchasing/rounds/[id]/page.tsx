import Link from 'next/link';
import { notFound } from 'next/navigation';
import type { ReactNode } from 'react';
import { fmtDate, fmtNumber } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { COST_STATES, COSTS, EXCEPTIONS, RULES, TAX, TECH_RESULTS, type Instruction, type Offer, type RoundDetail } from '@/lib/buying';
import { choose } from '@/lib/stock';
import { OfferChecks } from '@/components/assist/offer-checks';
import { Action, type FieldSpec } from '@/components/action';
import { History } from '@/components/decision';
import { DocRef, LINK, note, pick, text } from '@/components/engineering/shared';
import { choices, Decision, mine, money, OrderRow, paper, roundFields, YES } from '@/components/buying/shared';
import { orderFields } from '@/components/buying/order-fields';
import { day, isId, qty, sentence } from '@/components/stock/shared';
import { Badge, Empty, Facts, PageHeader, Section, Split, StateBadge } from '@/components/ui/display';
import { Table, Td, Th, Tr } from '@/components/ui/table';
import { about, Decisions, StepPanel } from '@/components/buying/steps';
import { Journey } from '@/components/buying/journey';

export const metadata = { title: 'Offers' };

export default async function RoundPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = isId(id) ? await read<RoundDetail | null>('get_buy_round', { p_id: id }) : null;
  if (!d) notFound();
  const { round: z, can, instruction: i, lines } = d;
  const current = d.offers.filter((o) => o.is_current && !o.withdrawn_reason);
  const old = d.offers.filter((o) => !o.is_current || o.withdrawn_reason);
  const toCheck = current.flatMap((o) => o.lines).filter((l) => ['pending', 'clarify'].includes(l.tech_state)).length;
  const short = lines.filter((l) => l.counts.eligible < (l.counts.needed ?? 1));
  const ordered = d.orders.find((x) => x.state === 'review');
  const checkFirst = can.assess ? current.find((o) => o.assessable && o.lines.some((l) => ['pending', 'clarify'].includes(l.tech_state))) : undefined;
  const awardable = can.award ? current.find((o) => mayAward(o, d)) : undefined;
  const [suppliers, change] = await Promise.all([can.offers ? choices('suppliers') : [], can.instruct || can.adjust ? roundFields({ project: z.project_id, from: d.proposed ?? i }) : []]);
  const step = z.state === 'review' ? (!d.review || d.review.request.state === 'open' ? 'The financial approver decides. No supplier is asked before that.' : 'Finance returned it. Correct it and send it again.')
    : z.state === 'open' ? (ordered ? `Finance decides on the order for ${ordered.supplier}.` : can.assess && toCheck ? 'Compare the offered models with the specification.' : !d.invited.length ? 'Ask the suppliers for their offers.' : d.missing.length ? `A required supplier is still missing: ${d.missing.map((m) => m.supplier).join(', ')}.` : short.length && toCheck ? 'An engineer compares the new offers with the specification.' : short.length ? 'More valid offers are needed before an order can be proposed.' : can.award ? 'The offers are complete. Propose the order.' : 'The offers are complete. Accounting proposes the order.')
    : z.state === 'awarded' ? 'The order is made from these offers.' : z.close_reason ?? 'This was stopped.';
  const phase = z.state === 'review' ? 'fix' : z.state !== 'open' ? 'done' : ordered ? 'ordered' : can.assess && toCheck ? 'assess' : !d.invited.length ? 'ask' : d.missing.length || (short.length && !toCheck) ? 'more' : short.length ? 'wait' : 'award';
  const offerFields: FieldSpec[] = can.offers ? [
    pick('supplier_id', 'Supplier', suppliers, { required: true }), text('quote_no', 'Number of the offer', '', { required: true }), day('issued_on', 'Dated', '', { required: true }), day('expires_on', 'Valid until', '', { help: 'Without this date the offer cannot be ordered.' }), text('currency', 'Currency', i?.currency ?? '', { required: true }), pick('tax_basis', 'Tax', choose(TAX), { required: true }),
    { name: 'lines', label: 'Offered lines', type: 'rows', required: true, help: 'Leave price and quantity empty for a line this supplier did not quote.', columns: [{ name: 'line', label: 'Needed', options: lines.map((l) => ({ value: l.id, label: `${l.description}, ${qty(l.quantity, l.unit)}` })) }, { name: 'model', label: 'Offered model', optional: true }, { name: 'units', label: 'Quantity offered', optional: true }, { name: 'unit_price', label: 'Price for one', optional: true }, { name: 'unit_name', label: 'Sold in, if different', optional: true }, { name: 'factor', label: 'Units in one of these', optional: true }, { name: 'pack', label: 'Sold only in multiples of', optional: true }, { name: 'min_units', label: 'Smallest order', optional: true }, { name: 'substitute', label: 'It is another model', options: YES, optional: true }], defaultRows: lines.map((l) => ({ line: l.id })) },
    { name: 'costs', label: 'Other costs', type: 'rows', help: 'Say “unknown” when the offer does not tell. Unknown is never counted as zero.', columns: [{ name: 'kind', label: 'Cost', options: choose(COSTS) }, { name: 'status', label: 'What the offer says', options: choose(COST_STATES) }, { name: 'amount', label: 'Amount', optional: true }, { name: 'payee', label: 'Paid to', options: [{ value: 'supplier', label: 'This supplier' }, { value: 'other', label: 'Somebody else' }], optional: true }], defaultRows: [{ kind: 'delivery', status: 'unknown' }] },
    text('discount', 'Discount on the whole offer', '', { type: 'number' }), day('arrives_on', 'Promised delivery', ''), pick('date_basis', 'The delivery date is', [{ value: 'estimate', label: 'An estimate' }, { value: 'confirmed', label: 'Confirmed' }]), text('delivery_point', 'Delivered to', ''), text('payment_terms', 'Payment terms', '', { type: 'textarea' }), text('warranty', 'Warranty', ''), text('exclusions', 'Not included', '', { type: 'textarea' }),
    paper('Original offer', { project: z.project_id, cls: 'FILE.A30', required: true }), paper('Technical pages without prices', { project: z.project_id, cls: 'FILE.A29', company: 'FILE.C08', name: 'extract_file', target: 'extract_id', help: 'The engineer sees these pages and no price.' }), { name: 'bank_changed', label: 'It shows different bank details than before', type: 'checkbox', help: 'Payments to this supplier stop until the details are checked.' },
  ] : [];
  return (
    <>
      <PageHeader back={{ href: '/purchasing?view=sourcing', label: 'Offers' }} kicker={<><span className="num">{z.ref}</span> · {z.project_open ? <Link className={LINK} href={`/projects/${z.project_id}/purchasing`}>{z.project}</Link> : z.project ?? 'Company'}</>} title={z.title} state={<><StateBadge kind="buy_round" state={z.state} />{z.late ? <Badge tone="danger">Answers overdue</Badge> : null}</>} />
      <Journey kind="buy_round" state={z.state} history={d.history} />
      <StepPanel text={step} reviews={[d.review, ...current.map((o) => o.review)]} decide={mine(d.review) ? 'Decide how offers are asked for.' : 'Decide on the other model that a supplier offers.'} wait={z.state === 'review' ? step : null}
        idle={z.state !== 'open' && z.state !== 'review'} mine={phase === 'fix' ? can.instruct : phase === 'assess' ? Boolean(checkFirst) : phase === 'award' ? Boolean(awardable) : (phase === 'ask' || phase === 'more') && can.offers}
        to={phase === 'ordered' ? { href: `/purchasing/orders/${ordered!.id}`, label: `Open the order ${ordered!.po_no ?? ordered!.ref}` } : phase === 'assess' ? checkFirst && { href: `#${checkFirst.id}`, label: 'Go to the offer' } : phase === 'award' && awardable && { href: `#${awardable.id}`, label: current.length > 1 ? 'Compare the offers' : 'Go to the offer' }}>
        {can.offers ? <Action label="Register an offer" variant={phase === 'more' ? 'primary' : 'secondary'} operation="offer.save" base={{ round_id: z.id }} description="A new offer of the same supplier replaces the earlier one. The earlier one stays on the record." fields={offerFields} /> : null}
        {can.offers ? <Action label="Record who was asked" variant={phase === 'ask' ? 'primary' : 'secondary'} operation="round.invite" base={{ round_id: z.id }} fields={[pick('supplier_id', 'Supplier', suppliers, { required: true }), text('channel', 'How they were asked', '', { help: 'For example email or telephone.' }), day('on', 'Date', ''), { name: 'declined', label: 'They do not want to offer', type: 'checkbox' }, { ...note('What they said', false), showIf: { field: 'declined', equals: true } }]} /> : null}
        {can.adjust ? <Action label="Adjust before deciding" operation="round.adjust" base={{ round_id: z.id }} fields={change} /> : null}
        {can.instruct ? <Action label={z.state === 'review' ? 'Correct and send again' : 'Change how offers are asked for'} variant={z.state === 'review' ? 'primary' : 'secondary'} operation="round.save" base={{ round_id: z.id }} description="Finance decides again. Until then the present rules stay in force." fields={change} /> : null}
        {can.cancel ? <Action label="Stop" operation="round.cancel" base={{ round_id: z.id }} title="Stop asking for offers" fields={[note('Reason', true, 'reason')]} /> : null}
      </StepPanel>
      <Split side={<>
        {d.invited.length ? <Section title="Suppliers asked" count={d.invited.length} className="mb-5">{d.invited.map((v) => <div key={v.supplier_id} className="flex flex-wrap items-start justify-between gap-3 border-b border-rule px-4 py-3 text-sm"><span><span className="font-semibold">{v.supplier}</span>{v.rule && v.rule !== 'may' ? <span className="text-muted"> · {RULES[v.rule]}</span> : null}{v.decline_note ? <span className="block">{v.decline_note}</span> : null}</span><span className="num">{v.offered ? <Badge tone="ok">Offer received</Badge> : v.declined_on ? `Declined ${fmtDate(v.declined_on)}` : v.invited_on ? `Asked ${fmtDate(v.invited_on)}${v.channel ? `, ${v.channel}` : ''}` : 'Not asked yet'}</span></div>)}</Section> : null}
        {i ? <Rules i={i} title={i.state === 'approved' ? `Rules for asking, version ${i.version}` : 'Proposed rules'} /> : null}
        {d.proposed ? <Rules i={d.proposed} title={`Proposed change, version ${d.proposed.version}`} /> : null}
        {d.review && d.review.request.state !== 'open' ? <Decision a={d.review} /> : null}
        <Section title="History" count={d.history.length}><History events={d.history} /></Section>
      </>}>
        <Decisions items={[{ a: d.review }, ...current.map((o) => about(o.review, o.id))]} />
        <Section title="What is needed" count={lines.length} className="mb-5">{lines.map((l) => <div key={l.id} className="flex flex-wrap items-start justify-between gap-3 border-b border-rule px-4 py-3 text-sm">
          <div className="min-w-0"><p><Link className={LINK} href={`/purchasing/requests/${l.request_id}#${l.need_id}`}>{l.description}</Link>, <span className="num">{qty(l.quantity, l.unit)}</span></p><p className="whitespace-pre-wrap text-muted">{l.specification}</p><DocRef doc={l.spec} files />{l.changed ? <p className="font-semibold text-danger">The request changed after offers were asked for.</p> : null}</div>
          <div className="ml-auto text-right"><p className="num">Needed {fmtDate(l.needed_on)}</p>{l.counts.needed !== null ? <p className={`num ${l.counts.eligible < l.counts.needed ? 'font-semibold' : 'text-ok'}`}>{l.counts.eligible} of {l.counts.needed} valid offers</p> : null}<p className="num text-muted">{l.counts.invited} asked, {l.counts.responded} answered</p></div>
        </div>)}</Section>
        {current.filter((x) => x.comparison).length > 1 ? <Compare offers={current} /> : null}
        <Section title="Offers" count={current.length} className="mb-5">{current.length ? await Promise.all(current.map((o) => OfferItem({ o, d }))) : <Empty>{z.state === 'review' ? 'Offers can be registered after the decision.' : 'No offer is registered yet.'}</Empty>}</Section>
        {current.length ? <OfferChecks roundId={z.id} /> : null}
        {d.orders.length ? <Section title="Orders from these offers" count={d.orders.length} className="mb-5">{d.orders.map((x) => <OrderRow key={x.id} x={x} />)}</Section> : null}
        {old.length ? <Section title="Earlier offers" count={old.length} className="mb-5">{old.map((o) => <div key={o.id} className="flex flex-wrap items-start justify-between gap-3 border-b border-rule px-4 py-3 text-sm"><span>{o.supplier}, offer {o.quote_no} <span className="num text-muted">{o.ref}, revision {o.revision_no}</span>{o.withdrawn_reason ? <span className="block">Withdrawn: {o.withdrawn_reason}</span> : null}<span className="block"><DocRef doc={o.document} files /></span></span>{o.comparison ? <span className="num">{money(o.comparison.total, o.comparison.currency)}</span> : null}</div>)}</Section> : null}
      </Split>
    </>
  );
}

function Rules({ i, title }: { i: Instruction; title: string }) {
  return <Section title={title} className="mb-5"><Facts items={[['Valid offers for each line', i.min_offers], ['Suppliers', i.suppliers.length ? i.suppliers.map((s) => `${s.supplier} (${RULES[s.rule].toLowerCase()})`).join(', ') : 'The accountant chooses'], ['Fewer offers because', i.exception_kind ? `${EXCEPTIONS[i.exception_kind]}: ${i.exception_reason}` : null], ['Emergency reviewed on', i.review_on ? fmtDate(i.review_on) : null], ['Compared in', `${i.currency}, ${TAX[i.tax_basis].toLowerCase()}`], ['Exchange rates', i.rates.length ? i.rates.map((r) => `1 ${r.currency} = ${fmtNumber(r.rate, 6)} ${i.currency} (${r.source}, ${fmtDate(r.on)})`).join('; ') : null], ['Delivered to', i.delivery_point], ['Budget basis', i.budget_basis], ['Answers by', fmtDate(i.respond_by)], ['Compare by', i.compare_by ? fmtDate(i.compare_by) : null], ['Accountant', [i.accountant, i.backup].filter(Boolean).join(', backup ')], ['Hears about delays', i.escalate], ['Different suppliers per line', i.partial_ok ? 'Allowed' : 'Not allowed'], ['Other models', i.alternatives_ok ? 'May be offered' : 'Not allowed'], ['Terms', i.terms]]} /></Section>;
}

/** The offers side by side, from the figures of the comparison. */
function Compare({ offers }: { offers: Offer[] }) {
  const yes = (ok: boolean) => (ok ? 'Yes' : <span className="font-semibold text-warn">No</span>);
  return (
    <Section title="Offers side by side" count={offers.length} className="mb-5">
      <Table label="Offers side by side" minWidth="40rem" stickyFirst head={<><Th>Supplier</Th><Th num>Total to compare</Th><Th>Delivery</Th><Th>Valid until</Th><Th>All lines</Th><Th>Full quantity</Th><Th>Costs known</Th></>}>
        {offers.map((o) => {
          const c = o.comparison;
          return (
            <Tr key={o.id}>
              <Td><Link className={LINK} href={`#${o.id}`}>{o.supplier}</Link></Td>
              <Td num className="font-semibold">{c ? c.compare_total !== null ? money(c.compare_total, c.compare_currency) : 'No exchange rate' : '–'}{c?.unknown ? <span className="block font-normal text-warn">{sentence(c.unknown.split(', ').map((k) => (COSTS[k] ?? k).toLowerCase().replace(/ costs$/, '')).join(', '))} cost unknown</span> : null}</Td>
              <Td className="num">{o.arrives_on ? `${fmtDate(o.arrives_on)}${o.date_basis === 'confirmed' ? '' : ', estimate'}` : '–'}</Td>
              <Td className={o.expired ? 'num font-semibold text-danger' : 'num'}>{o.expires_on ? fmtDate(o.expires_on) : 'No date'}</Td>
              <Td>{c ? yes(c.all_lines) : '–'}</Td><Td>{c ? yes(c.full_quantity) : '–'}</Td><Td>{c ? c.unknown ? yes(false) : c.estimated ? 'With estimates' : 'Yes' : '–'}</Td>
            </Tr>
          );
        })}
      </Table>
    </Section>
  );
}

const mayAward = (o: Offer, d: RoundDetail) => {
  const usable = o.lines.filter((l) => l.eligible);
  return usable.length > 0 && !o.expired && usable.every((l) => { const n = d.lines.find((x) => x.id === l.round_line_id); return !n || n.counts.eligible >= (n.counts.needed ?? 1); });
};

async function OfferItem({ o, d }: { o: Offer; d: RoundDetail }) {
  const { can, round: z } = d;
  const c = o.comparison;
  const open = z.state === 'open';
  const assess = can.assess && o.lines.filter((l) => l.tech_state !== 'not_needed');
  const costs: ReactNode = o.costs?.length ? o.costs.map((x) => `${COSTS[x.kind] ?? x.kind}: ${x.amount !== undefined ? `${money(x.amount, o.currency)}${x.status === 'estimate' ? ' (estimate)' : ''}` : COST_STATES[x.status].toLowerCase()}${x.payee === 'other' ? ', paid to somebody else' : ''}`).join('; ') : null;
  return (
    <div key={o.id} id={o.id} className="border-b-8 border-ground">
      <div className="flex flex-wrap items-start justify-between gap-3 px-4 py-3">
        <div><h3 className="text-base">{o.supplier}</h3><p className="num text-sm text-muted">Offer {o.quote_no}, {fmtDate(o.issued_on)}, {o.ref}{o.revision_no > 1 ? `, revision ${o.revision_no}` : ''}</p></div>
        <div className="ml-auto text-right">{c ? <><p className="num text-lg font-semibold">{c.compare_total !== null ? money(c.compare_total, c.compare_currency) : 'No exchange rate'}</p>{c.currency !== c.compare_currency ? <p className="num text-sm text-muted">{money(c.total, c.currency)}</p> : null}</> : null}
          <p className="flex flex-wrap justify-end gap-1">{o.expired ? <Badge tone="danger">{o.expires_on ? 'Expired' : 'No validity date'}</Badge> : <Badge>Valid until {fmtDate(o.expires_on)}</Badge>}{c?.unknown ? <Badge tone="warn">Cost unknown: {c.unknown.split(', ').map((k) => (COSTS[k] ?? k).toLowerCase()).join(', ')}</Badge> : null}{c?.estimated ? <Badge tone="warn">With estimates</Badge> : null}{c && !c.all_lines ? <Badge tone="warn">Not all lines</Badge> : null}{c && !c.full_quantity ? <Badge tone="warn">Less than needed</Badge> : null}{c && !c.tax_matches ? <Badge tone="danger">Other tax basis</Badge> : null}</p></div>
      </div>
      {o.lines.map((l) => <div key={l.id} className="flex flex-wrap items-start justify-between gap-3 border-t border-rule px-4 py-2 text-sm">
        <div className="min-w-0"><p className="font-semibold">{l.model}{l.substitute ? <span className="font-normal text-muted"> · other model</span> : null}</p><p className="num text-muted">For {l.need}: {qty(l.units, l.unit_name)}{Number(l.factor) !== 1 ? ` of ${qty(l.factor, l.unit)}` : ''}{Number(l.must_buy) > Number(l.asked) ? `. ${qty(l.must_buy, l.unit)} must be bought for ${qty(l.asked)}` : ''}</p>{l.tech_note ? <p>{l.tech_by}: {l.tech_note}</p> : null}</div>
        <div className="ml-auto flex flex-col items-end gap-1"><StateBadge kind="buy_tech" state={l.tech_state} />{l.unit_price !== null ? <span className="num">{money(l.unit_price, o.currency)} each</span> : null}</div></div>)}
      <Facts items={[['Delivery', o.arrives_on ? `${fmtDate(o.arrives_on)}${o.date_basis === 'confirmed' ? ', confirmed' : ', estimate'}` : null], ['Delivered to', o.delivery_point], ['Other costs', costs], ['Discount', Number(o.discount) ? money(o.discount, o.currency) : null], ['Tax', TAX[o.tax_basis]], ['Payment terms', o.payment_terms], ['Warranty', o.warranty], ['Not included', o.exclusions], ['Original offer', o.document ? <DocRef key="d" doc={o.document} files /> : null], ['Technical pages', o.extract ? <DocRef key="e" doc={o.extract} files /> : null]]} />
      {open && can.assess && !o.assessable ? <p className="px-4 py-3 text-sm font-semibold">Accounting must first attach the technical pages without prices.</p> : null}
      <div className="flex flex-wrap gap-2 px-4 py-3 empty:hidden">
        {assess && assess.length && o.assessable && o.review?.request.state !== 'open' ? <Action label={assess.some((l) => l.tech_state === 'pending') ? 'Check technically' : 'Check again'} variant={assess.some((l) => l.tech_state === 'pending') ? 'primary' : 'secondary'} title={`Offer of ${o.supplier}`} operation="offer.assess" base={{ offer_id: o.id }} description="Compare each model with the specification. Another model also needs the technical approver." fields={[{ name: 'lines', label: 'Result for each line', type: 'rows', required: true, columns: [{ name: 'line', label: 'Offered', options: assess.map((l) => ({ value: l.id, label: l.model })) }, { name: 'result', label: 'Result', options: choose(TECH_RESULTS) }, { name: 'note', label: 'What you compared', optional: true }], defaultRows: assess.map((l) => ({ line: l.id })) }]} /> : null}
        {can.award && mayAward(o, d) ? <Action label="Propose the order" variant={d.orders.some((x) => x.state === 'review') ? 'secondary' : 'primary'} title={`Order from ${o.supplier}`} operation="order.propose" base={{ offer_id: o.id }} redirectTo="/purchasing/orders/{order_id}" description="Finance decides. The buyer can send the order only after that." fields={await orderFields({ project: z.project_id, offer: o, place: d.place_id, deliverTo: d.instruction?.delivery_point })} /> : null}
        {can.offers ? <Action size="sm" label="Longer validity" operation="offer.extend" base={{ offer_id: o.id }} fields={[day('expires_on', 'Valid until', '', { required: true }), paper('Confirmation of the supplier', { project: z.project_id, cls: 'FILE.A30', required: true })]} /> : null}
        {can.offers ? <Action size="sm" label="Withdrawn" title="The supplier withdrew the offer" operation="offer.withdraw" base={{ offer_id: o.id }} fields={[note('Reason', true, 'reason')]} /> : null}
      </div>
    </div>
  );
}
