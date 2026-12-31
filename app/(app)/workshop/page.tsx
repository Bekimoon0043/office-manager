import type { Metadata } from 'next';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDate, fmtMoney, fmtNumber } from '@/lib/format';
import { read } from '@/lib/core/queries';
import type { WorkshopChoices, WorkshopHome } from '@/lib/growth/types';
import { CapacityBar } from '@/components/growth/capacity';
import { Do } from '@/components/growth/shared';
import { DefinitionButton, OrderButton, OrderLine } from '@/components/growth/workshop';
import { LINK, note, pick, text } from '@/components/engineering/shared';
import { List, day, number, qty } from '@/components/stock/shared';
import { Empty, NextStep, PageHeader, Row, RowLink, Section, StateBadge, StatTiles, Tabs } from '@/components/ui/display';
import { StateChart } from '@/components/graphs/state-chart';

export const metadata: Metadata = { title: 'Workshop' };

export default async function WorkshopPage({ searchParams }: { searchParams: Promise<{ view?: string }> }) {
  const [sp, d, c] = await Promise.all([searchParams, read<WorkshopHome | null>('workshop_home'), read<WorkshopChoices | null>('workshop_choices')]);
  if (!d || !c) notFound();
  const { can } = d, live = d.orders.filter((o) => !['closed', 'cancelled'].includes(o.state)), late = live.filter((o) => o.late), stops = d.definitions.filter((x) => x.problem), waiting = live.reduce((n, o) => n + Number(o.waiting), 0);
  const views = [['orders', 'Orders'], ['definitions', 'Definitions'], ...(d.rates ? [['rates', 'Rates']] : [])], view = views.find(([k]) => k === sp.view)?.[0] ?? 'orders', me = d.mine[0], short = d.shortages[0];
  return (
    <>
      <PageHeader title="Workshop" kicker="Growth" actions={<><Link className={`${LINK} self-center text-sm`} href="/workshop/trace">Trace a lot</Link>{view === 'definitions' ? (can.define ? <DefinitionButton c={c} /> : null) : view === 'rates' ? (can.rate ? <Do op="workshop.rate" kit="rate" variant="primary" label="Propose a rate" title="Propose a rate" description="Finance decides. A cost sheet uses only approved rates." fields={[
        pick('kind', 'Rate for', [{ value: 'labor', label: 'One hour of work' }, { value: 'machine', label: 'One hour of a machine' }], { required: true }), pick('center_id', 'Only for this work center', c.centers), number('amount', 'Amount for one hour'), text('currency', 'Currency', 'ETB', { required: true }), day('starts_on', 'From', undefined, { required: true }), day('ends_on', 'Until'), note('How it was worked out', true, 'basis')]} /> : null) : can.plan ? <OrderButton c={c} /> : null}</>} />
      {me ? <NextStep mine text={`${me.inspector ? 'Inspect' : 'Do'}: ${me.step}, ${me.item}. ${fmtNumber(me.left) || '0'} left.`}><Link className={LINK} href={`/workshop/orders/${me.order_id}?view=${me.inspector ? 'units' : 'work'}`}>Open the order</Link></NextStep>
        : short ? <NextStep text={`${short.item} is missing for ${short.order}, ${qty(short.quantity, short.unit)}.`} holder={short.owner}><Link className={LINK} href={`/workshop/orders/${short.order_id}?view=material`}>Open the order</Link></NextStep>
        : late.length ? <NextStep text={`${late[0].ref} is late. It was due on ${fmtDate(late[0].due_on)}.`} holder={late[0].planner}><Link className={LINK} href={`/workshop/orders/${late[0].id}`}>Open the order</Link></NextStep>
        : <NextStep idle text={live.length ? 'Every open order is on time and has its material.' : 'No order is open.'} />}
      <StatTiles items={[{ label: 'Open orders', value: live.length }, { label: 'Late', value: late.length, tone: late.length ? 'danger' : undefined }, { label: 'Missing materials', value: d.shortages.length, tone: d.shortages.length ? 'danger' : undefined, href: d.shortages.length ? '#missing' : undefined }, { label: 'To be inspected', value: fmtNumber(waiting) || 0, tone: waiting ? 'warn' : undefined }]} />
      <Tabs current={view} tabs={views.map(([key, label]) => ({ key, label, href: `/workshop?view=${key}` }))} />
      {view === 'definitions' ? <Section title="Definitions" count={d.definitions.length}><List rows={d.definitions} empty="No definition is prepared. A definition says what is made, from which material, in which steps and with which checks." keep={30}>{(x) => <RowLink key={x.id} href={`/workshop/definitions/${x.id}`} refText={x.ref} title={`${x.item}${x.variant ? ` ${x.variant}` : ''}, revision ${x.revision}`} emphasis={Boolean(x.problem)} meta={<><span>{x.owner}</span><span className="num">Valid from {fmtDate(x.effective_from)}</span>{x.problem ? <span className="font-semibold text-danger">{x.problem}</span> : null}</>} right={<StateBadge kind="ws_definition" state={x.state} />} />}</List></Section>
        : view === 'rates' ? <Section title="Rates for cost sheets" count={d.rates?.length}><List rows={d.rates ?? []} empty="No rate is approved yet. Until then a cost sheet shows what is missing.">{(x) => <Row key={x.id}><div id={x.id} className="flex flex-wrap items-start justify-between gap-2"><p className="font-semibold">{x.kind === 'labor' ? 'Work' : 'Machine'}{x.center ? `, ${x.center}` : ''}: <span className="num">{fmtMoney(x.amount, x.currency)} for one hour</span></p><StateBadge kind="ws_definition" state={x.state} /></div><p>{x.basis}</p><p className="num text-muted">{x.ref}, from {fmtDate(x.starts_on)}{x.ends_on ? ` to ${fmtDate(x.ends_on)}` : ''}. Proposed by {x.proposed_by_name}{x.decided_by_name ? `, decided by ${x.decided_by_name}` : ''}</p></Row>}</List></Section>
        : <>
          {d.orders.length > 1 ? <StateChart title="Orders by step" kind="ws_order" unit={['order', 'orders']} states={d.orders.map((o) => o.state)} /> : null}
          {d.shortages.length ? <Section id="missing" title="Missing material" count={d.shortages.length} className="mb-5">{d.shortages.map((s) => <RowLink key={s.id} href={`/workshop/orders/${s.order_id}?view=material`} refText={s.order} title={`${s.item}, ${qty(s.quantity, s.unit)}${s.pieces ? `, ${s.pieces} pieces of ${fmtNumber(s.cut_length)} ${s.unit}` : ''}`} emphasis meta={<><span>With {s.owner}</span>{s.buy ? <span className="num">Ordered with {s.buy}</span> : <span className="font-semibold text-danger">Nothing is ordered</span>}</>} right={<span className="num text-muted">Needed {fmtDate(s.needed_on)}</span>} />)}</Section> : null}
          {stops.length ? <Section title="Drawings that changed" count={stops.length} className="mb-5">{stops.map((x) => <RowLink key={x.id} href={`/workshop/definitions/${x.id}`} refText={x.ref} title={x.item} emphasis meta={<span className="text-danger">{x.problem}</span>} />)}</Section> : null}
          {d.questions.length ? <Section title="Questioned lots" count={d.questions.length} className="mb-5">{d.questions.map((q) => <RowLink key={q.id} href={`/workshop/trace?question=${q.id}`} refText={q.ref} title={`${q.item}, ${q.lot}`} emphasis meta={<span>{q.reason}</span>} right={<span className="num text-muted">{fmtDate(q.opened_at)}</span>} />)}</Section> : null}
          <Section title="Orders" count={live.length} className="mb-5"><List rows={d.orders} empty="No order is planned. An order needs an approved definition and an open workshop." keep={25} first={(o) => !['closed', 'cancelled'].includes(o.state)}>{(o) => <OrderLine key={o.id} o={o} />}</List></Section>
          <Section title="Work centers today" count={d.centers.length}>{d.centers.length ? d.centers.map((x) => <RowLink key={x.id} href={`/growth/units/${x.id}`} title={x.name} meta={<><span>{x.capability}</span><span className="w-40"><CapacityBar d={x.today} /></span></>} right={x.state !== 'open' ? <StateBadge kind="ex_unit" state={x.state} /> : <span className="num text-muted">{x.today.working ? `${fmtNumber(x.today.free, 0) || '0'} of ${fmtNumber(x.today.shift, 0)} minutes free` : 'No working day'}</span>} />) : <Empty>No work center is registered. Management adds it under Optional functions.</Empty>}</Section>
        </>}
    </>
  );
}
