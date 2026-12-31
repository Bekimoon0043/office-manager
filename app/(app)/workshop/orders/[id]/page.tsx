import type { Metadata } from 'next';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDate, fmtMoney, fmtNumber } from '@/lib/format';
import { read } from '@/lib/core/queries';
import type { WorkOrder, WorkshopChoices } from '@/lib/growth/types';
import { ORIGIN, ROUTE } from '@/lib/growth/words';
import { Decision, Do, isOpen, waitsFor } from '@/components/growth/shared';
import { OrderButton, OrderProgress } from '@/components/growth/workshop';
import { Changes, Costs, MaterialView, UnitsView, WorkView } from '@/components/growth/order';
import { person } from '@/components/contracts/shared';
import { History } from '@/components/decision';
import { DocRef, LINK, note, pick } from '@/components/engineering/shared';
import { isId, qty } from '@/components/stock/shared';
import { Badge, Facts, NextStep, Notice, PageHeader, Row, Section, Split, StateBadge, StatTiles, Tabs } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Production order' };

export default async function OrderPage({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ view?: string }> }) {
  const [{ id }, sp] = await Promise.all([params, searchParams]);
  const [o, c] = isId(id) ? await Promise.all([read<WorkOrder | null>('get_workshop_order', { p_id: id }), read<WorkshopChoices | null>('workshop_choices')]) : [null, null];
  if (!o) notFound();
  const { can } = o, base = { order_id: o.id }, started = Boolean(o.released_at), open = o.changes.filter((x) => x.state !== 'done').length, short = o.needs.filter((n) => n.shortage).length, ready = o.units.filter((u) => u.state === 'ready').length;
  const views: Array<[string, string, number?]> = [['overview', 'Overview'], ...(started ? [['material', 'Material', short], ['work', 'Work'], ['units', 'Units and checks', ready], ['changes', 'Changes and outside work', open]] as Array<[string, string, number]> : []), ...(started && o.costs ? [['cost', 'Cost'] as [string, string]] : [])];
  const view = views.find(([k]) => k === sp.view)?.[0] ?? 'overview', href = (v: string) => `/workshop/orders/${o.id}?view=${v}`;
  return (
    <>
      <PageHeader back={{ href: '/workshop', label: 'Workshop' }} kicker={<><span className="num">{o.ref}</span> · Production order</>} title={`${o.item}${o.variant ? ` ${o.variant}` : ''}, ${qty(o.quantity, o.unit)}`} state={<><StateBadge kind="ws_order" state={o.state} />{o.late ? <Badge tone="danger">Late</Badge> : null}{o.origin === 'prototype' ? <Badge tone="gold">Experimental, not for a site</Badge> : null}</>} actions={<>
        {can.edit && c ? <OrderButton c={c} o={o} /> : null}
        {can.close ? <Do op="workshop.close" base={base} label="Close the order" title="Close the order" disabledReason={o.close_blocks.length ? o.close_blocks[0] : null} fields={[note('Note', false)]} /> : null}
        {can.cancel ? <Do op="workshop.close" base={{ ...base, cancel: true }} variant="danger" label="Cancel it" title="Cancel the order" description="Material that was issued must be returned or explained." fields={[note('Why')]} /> : null}</>} />
      <Next o={o} c={c} href={href} />
      <Decision approval={o.approval} />
      {o.parts.filter((p) => p.hold && !p.ended_at).map((p) => <Notice key={p.id} tone="danger" title="Work waits">{p.hold}. Record the change of the definition first.</Notice>)}
      {started ? <Tabs current={view} tabs={views.map(([key, label, count]) => ({ key, label, href: href(key), count: count || undefined }))} /> : null}
      {view === 'material' ? <MaterialView o={o} c={c} /> : view === 'work' ? <WorkView o={o} c={c} /> : view === 'units' ? <UnitsView o={o} /> : view === 'changes' ? <Changes o={o} /> : view === 'cost' ? <Costs o={o} /> : <Overview o={o} started={started} />}
    </>
  );
}

function Next({ o, c, href }: { o: WorkOrder; c: WorkshopChoices | null; href: (v: string) => string }) {
  const { can } = o, base = { order_id: o.id }, go = (v: string, label: string) => <Link className={LINK} href={href(v)}>{label}</Link>;
  if (o.state === 'closed') return <NextStep idle text={`Closed${o.closed_at ? ` on ${fmtDate(o.closed_at)}` : ''}. ${o.close_note ?? ''}`} />;
  if (o.state === 'cancelled') return <NextStep idle text={`Cancelled. ${o.close_note ?? ''}`} />;
  if (isOpen(o.approval)) return <NextStep text="Waiting for a decision." holder={waitsFor(o.approval)} />;
  if (['draft', 'returned'].includes(o.state)) return <NextStep mine={can.edit} text={can.edit ? 'Check the plan and send it for a decision.' : 'The planner is preparing it.'} holder={can.edit ? null : o.planner}>{can.edit ? <Do op="workshop.submit" base={base} variant="primary" label="Send for a decision" confirm="Send this order for a decision?" /> : null}</NextStep>;
  if (o.state === 'ready' && o.route === 'buy') return <NextStep text="Approved as a purchase. Link the purchase request that covers it." holder={o.planner}>{c ? <Do op="workshop.buy" base={base} label="Link the purchase" title="Link the purchase" fields={[pick('buy_request_id', 'Purchase request that was sent', c.buys, { required: true }), note('Note', false)]} /> : null}</NextStep>;
  if (o.state === 'ready') return <NextStep mine={can.release} holder={can.release ? null : 'the workshop lead'} text="Approved. Release it to ask the store for material and to start work.">{can.release ? <Do op="workshop.release" base={base} variant="primary" label="Release" title="Release the order" description="The definition is fixed for this order. Release does not add finished stock." fields={[person('operator_id', 'Who starts the work'), note('Note', false)]} /> : null}</NextStep>;
  const change = o.changes.find((x) => x.state !== 'done'), wait = o.uses.filter((x) => x.can_accept).length, inspect = o.units.filter((u) => u.state === 'ready').length, held = o.units.filter((u) => ['held', 'rejected'].includes(u.state)).length, short = o.needs.find((n) => n.shortage);
  if (change) return <NextStep mine={change.state === 'open' ? can.tec : can.lead} text={change.state === 'open' ? 'The definition changed. Decide which units keep the earlier revision.' : 'The change is decided. Start work again after everybody received the new drawing.'}>{go('changes', 'Open the change')}</NextStep>;
  if (inspect && can.review) return <NextStep mine text={`${inspect} finished ${inspect === 1 ? 'unit waits' : 'units wait'} for your inspection.`}>{go('units', 'Open the units')}</NextStep>;
  if (wait) return <NextStep mine text={`Confirm the use of material: ${wait}.`}>{go('material', 'Open the material')}</NextStep>;
  if (short) return <NextStep mine={can.plan} text={`${short.item} is missing.`} holder={can.plan ? null : o.planner}>{go('material', 'Open the material')}</NextStep>;
  if (held) return <NextStep mine={can.tec} text={`${held} ${held === 1 ? 'unit is' : 'units are'} on hold.`}>{go('units', 'Open the units')}</NextStep>;
  const step = o.steps.find((s) => Number(s.done) < Number(s.planned));
  if (step) return <NextStep mine={can.work} text={`${step.title}: ${fmtNumber(step.done) || '0'} of ${fmtNumber(step.planned)} done.`} holder={step.owner_name ?? 'nobody yet'}>{go('work', 'Open the work')}</NextStep>;
  return o.close_blocks.length ? <NextStep mine={can.close} text={o.close_blocks[0]}>{o.close_blocks.length > 1 ? <ul className="mt-1 list-disc pl-5 text-sm">{o.close_blocks.slice(1).map((x) => <li key={x}>{x}</li>)}</ul> : null}</NextStep> : <NextStep mine={can.close} text="Everything is accepted and explained. The order can close." />;
}

function Overview({ o, started }: { o: WorkOrder; started: boolean }) {
  return (
    <>
      {started ? <StatTiles items={[{ label: 'Accepted', value: `${fmtNumber(o.accepted) || 0} of ${fmtNumber(o.quantity)}`, tone: Number(o.accepted) >= Number(o.quantity) ? 'ok' : undefined }, { label: 'To be inspected', value: fmtNumber(o.waiting) || 0, tone: Number(o.waiting) ? 'warn' : undefined }, { label: 'On hold', value: fmtNumber(o.held) || 0, tone: Number(o.held) ? 'danger' : undefined }, { label: 'Missing materials', value: o.needs.filter((n) => n.shortage).length, tone: o.needs.some((n) => n.shortage) ? 'danger' : undefined }]} /> : null}
      <Split sideLabel="This order" side={<>
        <Section title="Details"><Facts items={[['Definition', <Link key="d" className={LINK} href={`/workshop/definitions/${o.definition_id}`}>Revision {o.revision}</Link>], ['Origin', ORIGIN[o.origin]], ['Route', ROUTE[o.route]], ['Why this way', o.route_reason], ['Other workshop', o.vendor], ['Workshop', <Link key="w" className={LINK} href={`/growth/units/${o.workshop_id}`}>{o.workshop}</Link>], ['Cost center', o.cost_center], ['Planner', o.planner], ['Engineer', o.engineer_name], ['Released by', o.released_by_name], ['Start', <span key="s" className="num">{fmtDate(o.starts_on)}</span>], ['Due', <span key="e" className="num">{fmtDate(o.due_on)}</span>], ['Extra spending', o.spend ? `${fmtMoney(o.spend, o.currency)}, ${o.spend_ref}` : null], ['Part of', o.parent ? <Link key="p" className={LINK} href={`/workshop/orders/${o.parent.id}`}>{o.parent.ref}</Link> : null], ['Internal project', o.charter ? <Link key="c" className={LINK} href={`/projects/${o.charter.id}`}>{o.charter.name}</Link> : null], ['Purchase', o.buy], ['May be split', o.may_split ? 'Yes' : 'No']]} /></Section>
        <Section title="History"><History events={o.history} /></Section>
      </>}>
        {started ? <Section title="Progress"><div className="px-4 py-3 sm:px-5"><OrderProgress o={o} /></div></Section> : null}
        <Section title="Why it is needed"><Row><p className="whitespace-pre-line">{o.reason}</p></Row></Section>
        <Section title="Where it goes" count={o.lines.length}>{o.lines.map((l) => <Row key={l.id}><div className="flex flex-wrap justify-between gap-2"><p className="font-semibold"><span className="num">{qty(l.quantity, o.unit)}</span> to {l.destination}</p><span className="num text-muted">Needed {fmtDate(l.needed_on)}</span></div><p className="text-muted">{[l.project ?? l.project_ref ?? 'Company stock', l.package].filter(Boolean).join(', ')}{l.sent ? `. ${l.sent} sent` : ''}</p></Row>)}</Section>
        {o.parts.length ? <Section title="Definition in use">{o.parts.map((p) => <Row key={p.id}><p className="font-semibold">Revision {p.revision}: <span className="num">{qty(p.quantity, o.unit)}</span>{p.ended_at ? <span className="text-muted"> (ended)</span> : null}</p><DocRef doc={p.drawing} /></Row>)}</Section> : null}
        {started && o.close_blocks.length ? <Section title="Before it can close" count={o.close_blocks.length}>{o.close_blocks.map((x) => <Row key={x}>{x}</Row>)}</Section> : null}
        {o.dispatches.length ? <Section title="Sent out" count={o.dispatches.length}>{o.dispatches.map((x) => <Row key={x.id}><div className="flex flex-wrap justify-between gap-2">{x.open ? <Link className={LINK} href={`/stock/transfers/${x.transfer_id}`}>{x.ref}</Link> : <span className="num">{x.ref}</span>}<StateBadge kind="stock_transfer" state={x.state} /></div><p className="num text-muted">{x.count} {x.count === 1 ? 'unit' : 'units'}</p></Row>)}</Section> : null}
      </Split>
    </>
  );
}
