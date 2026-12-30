import type { Metadata } from 'next';
import Link from 'next/link';
import { projectOptions } from '@/lib/data';
import { read } from '@/lib/session';
import { SUPPLIER_KINDS, TAX, type BuyingOverview } from '@/lib/buying';
import { choose } from '@/lib/stock';
import { Action } from '@/components/action';
import { note, pick, text } from '@/components/engineering/shared';
import { BudgetRow, CaseRow, choices, InvoiceItem, NeedRow, OrderRow, paper, PaymentRow, requestFields, roundFields, RoundRow, SettlementItem, ShipmentRow } from '@/components/buying/shared';
import { shipmentFields, supplierFields } from '@/components/buying/fields';
import { day, List, number, Waiting, Queue } from '@/components/stock/shared';
import { Badge, Empty, PageHeader, RowLink, Section, StateBadge, Tabs } from '@/components/ui/display';
import { Bars, ChartCard } from '@/components/graphs/parts';
import { StateChart } from '@/components/graphs/state-chart';
import { Yours } from '@/components/buying/yours';

export const metadata: Metadata = { title: 'Purchasing' };

const VIEWS = [['now', 'Now'], ['requests', 'Requests'], ['sourcing', 'Offers'], ['orders', 'Orders'], ['shipments', 'Shipments'], ['money', 'Payments and budgets'], ['suppliers', 'Suppliers']] as const;

export default async function PurchasingPage({ searchParams }: { searchParams: Promise<{ view?: string }> }) {
  const sp = await searchParams;
  const view = VIEWS.find(([k]) => k === sp.view)?.[0] ?? 'now';
  const o = await read<BuyingOverview | null>('buying_overview', { p_view: view });
  const tabs = VIEWS.map(([key, label]) => ({ key, label, href: key === 'now' ? '/purchasing' : `/purchasing?view=${key}` }));
  if (!o) return <><PageHeader title="Purchasing" /><Tabs current={view} tabs={tabs} /><Section><Empty>This part is open to the people who buy, pay and approve.</Empty></Section></>;
  const quiet = view === 'now' && ![o.needs, o.rounds, o.orders, o.shipments, o.payments, o.checks, o.cases].some((x) => x?.length);
  return (
    <>
      <PageHeader title="Purchasing" actions={await actions(view, o)} />
      <Tabs current={view} tabs={tabs} />
      {view === 'now' ? <Yours types={['buy_']} /> : null}
      {quiet ? <Section><Empty>Nothing waits for you here. Ask for what you need with “New request”.</Empty></Section> : null}
      {view === 'now' ? <>
        <Waiting items={[['checks', 'Expenses to check', o.checks], ['needs', 'Needed', o.needs], ['rounds', 'Offers', o.rounds], ['orders', 'Orders', o.orders], ['shipments', 'Shipments', o.shipments], ['payments', 'Payments and advances', o.payments], ['cases', 'Problems with suppliers', o.cases]]} />
        <Queue id="checks" title="Expenses to check" rows={o.checks}>{(s) => <SettlementItem key={s.id} s={s} />}</Queue>
        <Queue id="needs" title="Needed" rows={o.needs}>{(x) => <NeedRow key={x.id} x={x} />}</Queue>
        <Queue id="rounds" title="Offers" rows={o.rounds}>{(x) => <RoundRow key={x.id} x={x} />}</Queue>
        <Queue id="orders" title="Orders" rows={o.orders}>{(x) => <OrderRow key={x.id} x={x} />}</Queue>
        <Queue id="shipments" title="Shipments" rows={o.shipments}>{(x) => <ShipmentRow key={x.id} x={x} />}</Queue>
        <Queue id="payments" title="Payments and advances" rows={o.payments}>{(x) => <PaymentRow key={x.id} x={x} />}</Queue>
        <Queue id="cases" title="Problems with suppliers" rows={o.cases}>{(x) => <CaseRow key={x.id} x={x} />}</Queue>
      </> : null}
      {view === 'requests' ? <List rows={o.requests} empty="No purchase request yet.">{(q) => (
        <Section key={q.id} title={<Link className="hover:underline" href={`/purchasing/requests/${q.id}`}>{q.title}</Link>} count={q.lines.length} className="mb-5" action={<span className="text-sm text-muted"><span className="num">{q.ref}</span> · {q.project ?? 'Company'} · {q.requester}</span>}>
          <List rows={q.lines} empty="Nothing is listed on this request yet.">{(x) => <NeedRow key={x.id} x={x} showProject={false} />}</List>
        </Section>)}</List> : null}
      {view === 'sourcing' ? <Section title="Offers" count={o.rounds?.length}><List rows={o.rounds} empty="No offers were asked for yet.">{(x) => <RoundRow key={x.id} x={x} />}</List></Section> : null}
      {view === 'orders' ? <>
        {(o.orders?.length ?? 0) > 1 ? <StateChart title="Orders by step" kind="buy_order" unit={['order', 'orders']} states={o.orders!.map((x) => x.state)} /> : null}
        <Section title="Orders" count={o.orders?.length} className="mb-5"><List rows={o.orders} empty="No order yet.">{(x) => <OrderRow key={x.id} x={x} />}</List></Section>
        {o.cases?.length ? <Section title="Problems with suppliers" count={o.cases.length}>{o.cases.map((x) => <CaseRow key={x.id} x={x} />)}</Section> : null}
      </> : null}
      {view === 'shipments' ? <Section title="Shipments" count={o.shipments?.length}><List rows={o.shipments} empty="No shipment is planned.">{(x) => <ShipmentRow key={x.id} x={x} />}</List></Section> : null}
      {view === 'money' ? <>
        {(o.budgets?.length ?? 0) > 1 ? <ChartCard title="How much of each budget is ordered" note="A full line means the budget is used up." className="mb-5"><Bars unit={['percent', 'percent']} most={100} items={o.budgets!.filter((x) => Number(x.amount) > 0).map((x) => { const used = Math.round((Number(x.exposure) / Number(x.amount)) * 100); return { label: x.name, value: used, text: <span className={used > 100 ? 'font-semibold text-danger' : 'font-semibold'}>{used}%{used > 100 ? ', above the budget' : ''}</span>, href: `/purchasing/budgets/${x.id}` }; }).sort((a, b) => b.value - a.value).slice(0, 8)} /></ChartCard> : null}
        {o.budgets?.length || o.me.finance ? <Section title="Budget lines" count={o.budgets?.length} className="mb-5"><List rows={o.budgets} empty="No budget line is open. Nothing can be ordered without one.">{(x) => <BudgetRow key={x.id} x={x} />}</List></Section> : null}
        <Section title="Payments and advances" count={o.payments?.length} className="mb-5"><List rows={o.payments} empty="No payment yet.">{(x) => <PaymentRow key={x.id} x={x} />}</List></Section>
        {o.invoices?.length ? <Section title="Invoices" count={o.invoices.length} className="mb-5">{o.invoices.map((v) => <div key={v.id}><p className="px-4 pt-3 text-sm"><Link className="font-semibold text-brand hover:underline" href={v.order_id ? `/purchasing/orders/${v.order_id}` : `/purchasing/shipments/${v.shipment_id}`}>{v.supplier}{v.order ? `, ${v.order}` : ''}</Link></p><InvoiceItem v={v} me={o.me.id} can={{}} /></div>)}</Section> : null}
        {o.settlements?.length ? <Section title="Expenses" count={o.settlements.length}>{o.settlements.map((s) => <SettlementItem key={s.id} s={s} />)}</Section> : null}
      </> : null}
      {view === 'suppliers' && (o.suppliers?.filter((s) => s.orders).length ?? 0) > 1 ? <ChartCard title="Suppliers we order from most" className="mb-5"><Bars unit={['order', 'orders']} items={o.suppliers!.filter((s) => s.orders).sort((a, b) => b.orders - a.orders).slice(0, 6).map((s) => ({ label: s.name, value: s.orders, href: `/purchasing/suppliers/${s.id}` }))} /></ChartCard> : null}
      {view === 'suppliers' ? <Section title="Suppliers" count={o.suppliers?.length}><List rows={o.suppliers} empty="No supplier is recorded yet.">{(s) => (
        <RowLink key={s.id} href={`/purchasing/suppliers/${s.id}`} refText={s.ref} title={s.name} meta={<><span>{SUPPLIER_KINDS[s.kind]}</span>{s.country ? <span>{s.country}</span> : null}{s.products ? <span>{s.products}</span> : null}{s.problems ? <span className="font-semibold text-danger">{s.problems} open {s.problems === 1 ? 'problem' : 'problems'}</span> : null}</>}
          right={<>{!s.is_active ? <Badge>Not used</Badge> : null}{o.me.money ? s.payee === 'held' ? <Badge tone="danger">Payments stopped</Badge> : s.payee === 'verified' ? <Badge tone="ok">Payment details checked</Badge> : <StateBadge kind="buy_check" state={s.payee} /> : null}<span className="num text-muted">{s.orders} {s.orders === 1 ? 'order' : 'orders'}</span></>} />)}</List></Section> : null}
    </>
  );
}

async function actions(view: (typeof VIEWS)[number][0], o: BuyingOverview) {
  const me = o.me;
  const request = <Action label="New request" variant="primary" operation="request.save" redirectTo="/purchasing/requests/{request_id}" description="Name the purpose first. You list the goods or services on the next page." fields={await requestFields(await projectOptions())} />;
  if (view === 'sourcing' && me.accounts) {
    const needs = await choices('needs');
    return needs.length ? <Action label="Ask for offers for the company" operation="round.save" redirectTo="/purchasing/rounds/{round_id}" description="The financial approver decides on this before any supplier is asked. For a project, start from the project's purchasing page." fields={await roundFields({ project: null, needs })} /> : null;
  }
  if (view === 'shipments' && (me.accounts || me.buyer)) return <Action label="Plan a shipment" variant="primary" operation="shipment.save" redirectTo="/purchasing/shipments/{shipment_id}" description="One shipment can carry goods of several orders." fields={await shipmentFields()} />;
  if (view === 'suppliers' && (me.accounts || me.finance)) return <Action label="Add a supplier" variant="primary" operation="supplier.save" redirectTo="/purchasing/suppliers/{supplier_id}" fields={await supplierFields()} />;
  if (view === 'money') return <>
    {me.finance ? <Action label="Open a budget line" variant="primary" operation="budget.save" redirectTo="/purchasing/budgets/{budget_id}" description="Orders are checked against this amount. Every later change keeps the earlier amount and your reason." fields={[pick('project_id', 'Project', await projectOptions(), { help: 'Leave it empty for the company.' }), text('name', 'Name', '', { required: true, help: 'For example electrical material.' }), text('currency', 'Currency', 'ETB', { required: true }), pick('tax_basis', 'Tax', choose({ included: TAX.included, excluded: TAX.excluded }), { required: true }), number('amount', 'Approved amount'), note('Where this amount comes from', true, 'reason'), paper('Approved cost plan', { cls: 'FILE.A09' })]} /> : null}
    {me.accounts ? <Action label="Give an advance" operation="advance.request" redirectTo="/purchasing/payments/{payment_id}" description="For processing duties that have no order. Finance decides. An advance for an order starts on the order page." fields={[pick('budget_id', 'Budget line', await choices('budget_lines'), { required: true }), pick('holder_id', 'Who receives it', await choices('holders'), { required: true }), number('amount', 'Amount, in the currency of the budget line'), text('purpose', 'What it is for', '', { type: 'textarea', required: true }), day('settle_by', 'Settle by', '', { required: true })]} /> : null}
  </>;
  if (view === 'now' || view === 'requests') return request;
  return null;
}
