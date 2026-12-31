import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDate } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { PLANS, type NeedLine, type RequestDetail } from '@/lib/buying';
import { choose } from '@/lib/stock';
import { Action } from '@/components/action';
import { History } from '@/components/decision';
import { DocRef, LINK, note, pick, text } from '@/components/engineering/shared';
import { choices, lineFields, money, roundFields } from '@/components/buying/shared';
import { isId, number, qty } from '@/components/stock/shared';
import { Badge, Empty, Facts, PageHeader, Section, Split, StateBadge } from '@/components/ui/display';
import { about, Decisions, Past, StepPanel } from '@/components/buying/steps';

export const metadata = { title: 'Purchase request' };

export default async function RequestPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = isId(id) ? await read<RequestDetail | null>('get_buy_request', { p_id: id }) : null;
  if (!d) notFound();
  const { request: q, can, lines } = d;
  const draft = lines.filter((l) => ['draft', 'returned'].includes(l.stage));
  const late = lines.filter((l) => l.stage === 'cleared' && Number(l.figures.late_undecided) > 0);
  const noBudget = lines.filter((l) => l.stage === 'cleared' && !l.budget_id && Number(l.figures.gap) > 0);
  const toBuy = lines.filter((l) => l.stage === 'cleared' && Number(l.figures.gap) > 0 && !l.round_id && l.budget_id && !Number(l.figures.late_undecided));
  const [places, people, newLine] = can.edit ? await Promise.all([choices('places', q.project_id), choices('people'), lineFields({ project: q.project_id })]) : [[], [], []];
  const source = can.source && toBuy.length ? await roundFields({ project: q.project_id, needs: await choices('needs', q.project_id), picked: toBuy.map((l) => l.id), title: q.title }) : null;
  const step = !lines.length ? (can.edit ? 'List what you need.' : 'Nothing is listed yet.') : draft.length && can.edit ? (draft.some((l) => l.stage === 'returned') ? 'Correct the returned lines and send the request again.' : 'Send the request when the list is complete.')
    : late.length ? (can.plan ? 'Some goods on the way come too late. Decide what happens.' : 'Some goods on the way come too late. The project owner decides.') : noBudget.length ? (can.budget ? 'Name the budget line of each line that has none.' : 'Accounting names the budget line.') : toBuy.length ? (can.source ? 'Ask for offers.' : 'Accounting asks for offers.')
    : lines.some((l) => l.stage === 'review') ? 'The technical approver decides on the need.' : lines.every((l) => ['cancelled'].includes(l.stage)) ? 'This request is ended.' : 'Everything still needed is being bought or is covered.';
  const first = !lines.length || (draft.length > 0 && can.edit);
  const lead = first ? null : late.length ? (can.plan ? late[0] : null) : noBudget.length && can.budget ? noBudget[0] : null;
  const buy = !first && !late.length && !noBudget.length && Boolean(source);
  const quiet = !first && !late.length && !noBudget.length && !toBuy.length && !lines.some((l) => l.stage === 'review' || draft.includes(l));
  return (
    <>
      <PageHeader back={{ href: '/purchasing?view=requests', label: 'Requests' }} kicker={<><span className="num">{q.ref}</span> · {q.project_open && q.project_id ? <Link className={LINK} href={`/projects/${q.project_id}/purchasing`}>{q.project}</Link> : q.project ?? 'Company'}</>} title={q.title} />
      <StepPanel text={step} reviews={lines.map((l) => l.approval)} idle={quiet} mine={(first && can.edit) || Boolean(lead) || buy} to={lead && { href: `#${lead.id}`, label: 'Go to the line' }}>
        {can.edit && draft.length ? <Action label="Send the request" variant="primary" operation="request.submit" base={{ request_id: q.id }} confirm="Technical lines go to the technical approver. Routine lines go straight to purchasing." /> : null}
        {can.edit ? <Action label="Add a line" variant={lines.length ? 'secondary' : 'primary'} operation="request.line" base={{ request_id: q.id }} fields={newLine} /> : null}
        {source ? <Action label="Ask for offers" variant={buy ? 'primary' : 'secondary'} operation="round.save" redirectTo="/purchasing/rounds/{round_id}" description="The financial approver decides on this before any supplier is asked." fields={source} /> : null}
        {can.edit ? <Action label="Edit" operation="request.save" base={{ request_id: q.id }} fields={[text('title', 'Title', q.title, { required: true }), text('purpose', 'What it is for', q.purpose, { type: 'textarea', required: true }), pick('location_id', 'Deliver to', places, { defaultValue: q.location_id ?? '' }), pick('receiver_id', 'Who receives it', people, { defaultValue: q.receiver_id ?? '' }), pick('alternate_id', 'Second receiver', people, { defaultValue: q.alternate_id ?? '' }), text('site_contact', 'Contact on site', q.site_contact), text('access_note', 'Access and unloading', q.access_note)]} /> : null}
      </StepPanel>
      <Split side={<>
        <Section title="Details" className="mb-5"><Facts items={[['What it is for', q.purpose], ['Asked by', q.requester], ['Deliver to', q.place], ['Received by', [q.receiver, q.alternate].filter(Boolean).join(' or ') || null], ['Contact on site', q.site_contact], ['Access', q.access_note]]} /></Section>
        <Section title="History" count={d.history.length}><History events={d.history} /></Section>
      </>}>
        <Decisions items={lines.map((n) => about(n.approval, n.id))} />
        {lines.length ? await Promise.all(lines.map((n) => Line({ n, d }))) : <Section className="mb-5"><Empty>Nothing is listed on this request yet.</Empty></Section>}
      </Split>
    </>
  );
}

async function Line({ n, d }: { n: NeedLine; d: RequestDetail }) {
  const { can, request: q } = d;
  const f = n.figures;
  const live = n.stage === 'cleared';
  const editable = can.edit && ['draft', 'returned', 'cleared'].includes(n.stage) && !n.round_id && !n.orders.some((o) => !['cancelled', 'returned'].includes(o.state));
  const [fields, budgets] = await Promise.all([editable ? lineFields({ project: q.project_id, line: n }) : [], can.budget && live ? choices('budgets', q.project_id) : []]);
  const coming = [...n.orders.map((o) => ({ key: o.order_id, href: o.readable ? `/purchasing/orders/${o.order_id}` : null, name: `${o.po_no ?? 'Proposal'}, ${o.supplier}`, ...o })), ...n.inbound.map((s) => ({ key: s.supply_id, href: s.readable ? `/stock/supplies/${s.supply_id}` : null, name: `${s.ref}, ${s.supplier}`, accepted: 0, ...s }))];
  return (
    <Section key={n.id} id={n.id} title={`${n.description}, ${qty(n.quantity, n.unit)}`} className="mb-5" action={<StateBadge kind="buy_need" state={n.state} />}>
      {live ? <p className="num border-b border-rule px-4 py-3 text-sm">{qty(f.needed)} needed − {qty(f.from_stock)} from stock − {qty(f.inbound)} already on the way − {qty(f.ordered)} ordered = <strong>{qty(f.gap, n.unit)} to buy</strong></p> : null}
      <Facts items={[['Number', <span key="n" className="num">{n.ref}</span>], ['Specification', <span key="s" className="whitespace-pre-wrap">{n.specification}</span>], ['Drawing', n.spec ? <DocRef key="d" doc={n.spec} files /> : null], ['Item', n.item_id ? <Link key="i" className={LINK} href={`/stock/items/${n.item_id}`}>{n.item_ref}</Link> : 'Not in the item list'], ['Needed on', fmtDate(n.needed_on)], ['Work package', n.package], ['Budget line', n.budget ?? (live ? 'Not named yet' : null)], ['Technical check', n.technical ? 'Needed' : n.routine_reason],
        ['If it is late', n.delay_effect], ['Priority', n.priority === 'urgent' ? 'Urgent' : null], ['Bill of quantities', n.boq_ref ? `${n.boq_ref}${n.boq_quantity ? `, ${qty(n.boq_quantity, n.unit)}` : ''}` : null], ['More than the bill', n.beyond_reason], ['Suggested supplier', n.suggested], ['Only this source', n.sole_reason], ['Needed again because', n.overlap_reason], ['Estimate', n.est_amount ? money(n.est_amount, n.est_currency) : null], ['Ended because', n.cancel_reason]]} />
      {live && n.free_stock !== null && Number(f.gap) > 0 && Number(n.free_stock) > 0 ? <p className="border-b border-rule px-4 py-3 text-sm font-semibold">{qty(n.free_stock, n.unit)} are free in the company store. {n.demand ? <Link className={LINK} href={`/stock/requests/${n.demand.id}`}>Reserve them for this request</Link> : 'The store can cover part of the need.'}</p> : null}
      {n.demand && !(Number(n.free_stock) > 0 && Number(f.gap) > 0) ? <p className="border-b border-rule px-4 py-3 text-sm"><Link className={LINK} href={`/stock/requests/${n.demand.id}`}>See what the store reserved</Link></p> : null}
      {coming.map((o) => <div key={o.key} className="flex flex-wrap items-start justify-between gap-3 border-b border-rule px-4 py-3 text-sm">
        <div><p>{o.href ? <Link className={LINK} href={o.href}>{o.name}</Link> : <span className="font-semibold">{o.name}</span>}</p><p className="num text-muted">{qty(o.quantity, n.unit)} for this need{o.expected_on ? `, expected ${fmtDate(o.expected_on)}` : ''}</p>{o.plan ? <p>{PLANS[o.plan]}: {o.plan_note}</p> : null}</div>
        <div className="flex items-center gap-2">{o.late ? <Badge tone="danger">Too late</Badge> : null}{can.plan && o.late && o.supply_id ? <Action size="sm" variant="primary" label={o.plan ? 'Decide again' : 'Decide'} title="These goods come after they are needed" operation="need.plan" base={{ need_id: n.id, supply_id: o.supply_id }} fields={[pick('plan', 'What happens', choose(PLANS), { required: true }), note('Why, and who does it')]} /> : null}</div>
      </div>)}
      <div className="flex flex-wrap gap-2 px-4 py-3 empty:hidden">
        {n.round_id ? <Link className={`${LINK} inline-flex min-h-11 items-center`} href={`/purchasing/rounds/${n.round_id}`}>See the offers</Link> : null}
        {editable ? <Action size="sm" label="Edit" title={n.description} operation="request.line" base={{ request_id: q.id, need_id: n.id }} description={live ? 'The changed line must be sent and decided again.' : undefined} fields={fields} /> : null}
        {can.budget && live && budgets.length ? <Action size="sm" variant={n.budget_id ? 'secondary' : 'primary'} label={n.budget_id ? 'Change the budget line' : 'Name the budget line'} operation="need.budget" base={{ need_id: n.id }} fields={[pick('budget_id', 'Budget line', budgets, { required: true, defaultValue: n.budget_id ?? '' })]} /> : null}
        {can.inbound && live && n.inbound_options.length ? <Action size="sm" label="Count goods on the way" operation="need.inbound" base={{ need_id: n.id }} description="Goods already ordered that nobody has claimed yet." fields={[pick('supply_id', 'Delivery', n.inbound_options, { required: true }), number('quantity', `Quantity (${n.unit})`)]} /> : null}
        {can.cover && live && !q.project_id && n.item_id && Number(f.gap) > 0 ? <Action size="sm" label="Cover from the store" operation="need.cover" base={{ need_id: n.id }} fields={[number('quantity', `Quantity from the store (${n.unit})`), note('Where it is taken from')]} /> : null}
        {can.cancel && !['cancelled'].includes(n.stage) ? <Action size="sm" label="No longer needed" operation="need.cancel" base={{ need_id: n.id }} description="An order that is already sent is stopped on its own page." fields={[note('Reason', true, 'reason')]} /> : null}
      </div>
      <Past a={n.approval} />
    </Section>
  );
}
