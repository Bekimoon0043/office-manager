import type { Metadata } from 'next';
import Link from 'next/link';
import { projectOptions } from '@/lib/data';
import { fmtDate, fmtMoney, toLocalInput } from '@/lib/format';
import { read } from '@/lib/session';
import { CATEGORIES, COUNT_KINDS, PLACE_KINDS, SCHEDULE_KINDS, VALUE_STATES, choose, unitName, type Overview } from '@/lib/stock';
import { Action } from '@/components/action';
import { pick, text } from '@/components/engineering/shared';
import { itemFields } from '@/components/stock/fields';
import { CaseRow, ChangeRow, choices, CountRow, day, DemandRow, IssueRow, List, number, qty, ServiceRow, SupplyRow, TransferRow, UnitRow, Waiting, Queue } from '@/components/stock/shared';
import { Badge, Empty, Notice, PageHeader, RowLink, Section, StateBadge, Tabs } from '@/components/ui/display';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/form';
import { Yours } from '@/components/buying/yours';
import { Bars, ChartCard } from '@/components/graphs/parts';
import { tally } from '@/components/graphs/split';

export const metadata: Metadata = { title: 'Stock and assets' };

const VIEWS = [['now', 'Now'], ['mine', 'With me'], ['items', 'Items'], ['places', 'Places'], ['deliveries', 'Deliveries'], ['requests', 'Requests'], ['moves', 'Issues and transfers'], ['services', 'Service'], ['counts', 'Counts'], ['value', 'Cost']] as const;

export default async function StockPage({ searchParams }: { searchParams: Promise<{ view?: string; q?: string }> }) {
  const sp = await searchParams;
  const view = VIEWS.find(([k]) => k === sp.view)?.[0] ?? 'now';
  const o = await read<Overview | null>('stock_overview', { p_view: view });
  const tabs = VIEWS.map(([key, label]) => ({ key, label, href: key === 'now' ? '/stock' : `/stock?view=${key}` }));
  if (!o) return <><PageHeader title="Stock and assets" /><Tabs current={view} tabs={tabs.filter((t) => t.key !== 'value')} /><Section><Empty>The cost of stock is open to finance and management only.</Empty></Section></>;
  const me = o.me;
  return (
    <>
      <PageHeader title="Stock and assets" actions={<Actions o={o} view={view} />} />
      <Tabs current={view} tabs={tabs.filter((t) => t.key !== 'value' || me.finance)} />
      {view === 'now' ? <Yours types={['stock_']} /> : null}
      {view === 'now' ? <Now o={o} /> : null}
      {view === 'mine' ? <><Section title="With me now" count={o.held!.length} className="mb-5"><List rows={o.held} empty="You hold no company goods.">{(k) => <IssueRow key={k.id} x={k} showHolder={false} />}</List></Section>{o.past!.length ? <Section title="Settled"><List rows={o.past} empty="">{(k) => <IssueRow key={k.id} x={k} showHolder={false} />}</List></Section> : null}</> : null}
      {view === 'items' ? <Items o={o} q={(sp.q ?? '').trim().slice(0, 80)} /> : null}
      {view === 'places' ? <Section><List rows={o.places} empty="No place has been added. Management adds the first store.">{(l) => <RowLink key={l.id} href={`/stock/places/${l.id}`} emphasis={l.is_active && l.uncovered} refText={`${l.ref} · ${PLACE_KINDS[l.kind]}`} title={l.name} meta={<><span>Kept by {l.custodian}</span>{l.backup ? <span>Backup {l.backup}</span> : null}{l.project ? <span>{l.project}</span> : null}</>} right={<>{!l.is_active ? <Badge>Closed</Badge> : l.uncovered ? <Badge tone="danger">No active custodian</Badge> : null}<span className="num text-muted">{l.kinds_held} {l.kinds_held === 1 ? 'item' : 'items'}</span></>} />}</List></Section> : null}
      {view === 'deliveries' ? <Section><List rows={o.supplies} empty="No delivery is expected.">{(s) => <SupplyRow key={s.id} x={s} />}</List></Section> : null}
      {view === 'requests' ? <Section><List rows={o.demands} empty="No project has asked for stock.">{(d) => <DemandRow key={d.id} x={d} />}</List></Section> : null}
      {view === 'moves' ? <><Section title="Transfers between places" count={o.transfers!.length} className="mb-5"><List rows={o.transfers} empty="No transfer yet. Start one from the place the goods leave.">{(t) => <TransferRow key={t.id} x={t} />}</List></Section><Section title="Goods given to people" count={o.issues!.length}><List rows={o.issues} empty="Nothing has been issued.">{(k) => <IssueRow key={k.id} x={k} />}</List></Section></> : null}
      {view === 'services' ? <><Section title="Repairs, service and calibration" count={o.services!.length} className="mb-5"><List rows={o.services} empty="No unit needs service.">{(s) => <ServiceRow key={s.id} x={s} />}</List></Section>
        <Section title="Coming due" count={o.schedules!.length}><List rows={o.schedules} empty="No service, calibration or warranty date is recorded.">{(c) => <RowLink key={c.id} href={`/stock/units/${c.batch_id}#dates`} emphasis={c.late} refText={`${c.batch_ref} · ${SCHEDULE_KINDS[c.kind]}`} title={`${c.item}: ${c.title}`} meta={<span>With {c.owner}</span>} right={<span className={c.late ? 'num font-semibold text-danger' : 'num text-muted'}>{c.next_on ? fmtDate(c.next_on) : `at ${qty(c.next_reading, c.reading_unit)}`}</span>} />}</List></Section></> : null}
      {view === 'counts' ? <><Section title="Counts" count={o.counts!.length} className="mb-5"><List rows={o.counts} empty="No count has been started.">{(c) => <CountRow key={c.id} x={c} />}</List></Section>
        {o.accuracy && o.accuracy.comparable > 0 ? <p className="num mb-6 text-sm">In the last 12 months, {o.accuracy.matching} of {o.accuracy.comparable} counted lines matched the records.</p> : null}
        <Section title="Corrections and disposals" count={o.changes!.length} className="mb-5"><List rows={o.changes} empty="No correction or disposal has been requested.">{(c) => <ChangeRow key={c.id} x={c} />}</List></Section>
        <Section title="Discrepancies" count={o.cases!.length}><List rows={o.cases} empty="No discrepancy is recorded.">{(c) => <CaseRow key={c.id} x={c} />}</List></Section></> : null}
      {view === 'value' ? <><Section title="Recorded cost" className="mb-5">{o.totals!.length ? o.totals!.map((t) => <div key={`${t.status}${t.currency}`} className="flex flex-wrap items-start justify-between gap-3 border-b border-rule px-4 py-3 text-sm"><span className="font-semibold">{VALUE_STATES[t.status]}</span><span className="num">{t.amount !== null ? `${fmtMoney(t.amount, t.currency)} · ` : ''}{t.units} {t.units === 1 ? 'unit or lot' : 'units or lots'}</span></div>) : <Empty>Nothing is in stock.</Empty>}<p className="px-4 py-3 text-sm text-muted">These are recorded amounts, not account balances. Currencies are never added together.</p></Section>
        <Section title="Units and lots" count={o.units!.length}><List rows={o.units} empty="Nothing is in stock.">{(u) => <RowLink key={u.id} href={`/stock/units/${u.id}#cost`} emphasis={u.value_status === 'pending'} refText={u.ref} title={`${unitName(u)}, ${qty(u.quantity, u.unit)}`} right={<><StateBadge kind="stock_value" state={u.value_status} />{u.amount !== null ? <span className="num">{fmtMoney(u.amount, u.currency)}</span> : null}</>} />}</List></Section></> : null}
    </>
  );
}

async function Actions({ o, view }: { o: Overview; view: string }) {
  const { me } = o;
  if (view === 'items' && (me.store || me.engineer)) return <Action label="Add an item" variant="primary" operation="item.save" redirectTo="/stock/items/{item_id}" description="A reviewer checks it before it can be used, so the same thing is not listed twice." fields={itemFields(await choices('items'))} />;
  if (view === 'places' && me.management) {
    const [keepers, projects] = await Promise.all([choices('keepers'), projectOptions()]);
    return <Action label="Add a place" variant="primary" operation="stock.place" redirectTo="/stock/places/{location_id}" fields={[text('name', 'Name', '', { required: true }), pick('kind', 'Kind', choose(PLACE_KINDS), { required: true }), { ...pick('project_id', 'Project', projects, { required: true }), showIf: { field: 'kind', equals: 'site' } }, pick('custodian_id', 'Custodian', keepers, { required: true, help: keepers.length ? undefined : 'Nobody holds the custodian role yet. Give it under Administration, People.' }), pick('backup_id', 'Backup', keepers), text('address', 'Address', '')]} />;
  }
  if (view === 'deliveries' && (me.store || me.engineer || me.management)) {
    const [items, places, projects, people] = await Promise.all([choices('items'), choices('places'), projectOptions(), choices('people')]);
    return <Action label="Expect a delivery" variant="primary" operation="supply.save" redirectTo="/stock/supplies/{supply_id}" description="Records an order that was already placed, so that the store can receive against it. It is not a purchase approval." fields={[pick('item_id', 'Item', items, { required: true }), number('quantity', 'Quantity ordered'), text('supplier', 'Supplier', '', { required: true }), text('order_reference', 'Order reference', '', { required: true }), pick('buyer_id', 'Who bought it', people, { required: true, help: 'This person cannot inspect the goods.' }), pick('location_id', 'Where it arrives', places, { required: true }), pick('project_id', 'For project', projects, { help: 'Empty means company stock.' }), day('expected_on', 'Expected on')]} />;
  }
  if (view === 'requests') {
    const [items, projects] = await Promise.all([choices('items'), projectOptions()]);
    return projects.length ? <Action label="Request stock" variant="primary" operation="demand.save" redirectTo="/stock/requests/{demand_id}" fields={[pick('project_id', 'Project', projects, { required: true, defaultValue: projects.length === 1 ? projects[0].value : '' }), pick('item_id', 'Item', items, { required: true }), number('quantity', 'Quantity'), text('intended_use', 'What it is for', '', { required: true }), day('needed_on', 'Needed on', '', { required: true }), { name: 'one_piece', label: 'It must be one unbroken piece', type: 'checkbox', help: 'For cable or pipe that cannot be joined.' }]} /> : null;
  }
  if (view === 'counts' && (me.management || me.store || me.reviewer)) {
    const [keepers, reviewers] = await Promise.all([choices('keepers'), choices('inspected_by')]);
    return <Action label="Start a count" variant="primary" operation="count.create" redirectTo="/stock/counts/{count_id}" fields={[pick('kind', 'Kind', choose(COUNT_KINDS).filter((k) => me.management || k.value === 'cycle'), { required: true, help: 'An opening count records what already exists. A stocktake checks the records.' }), text('name', 'Name', '', { required: true }), text('cutoff_at', 'Quantities are stated as of', toLocalInput(new Date()), { type: 'datetime', required: true }), day('due_on', 'Finish by', '', { required: true }), pick('owner_id', 'Who runs it', keepers, { required: true }), pick('reviewer_id', 'Who checks it', reviewers, { required: true })]} />;
  }
  if (view === 'now') return <Button asChild variant="secondary"><Link href="/stock?view=requests">Request stock</Link></Button>;
  return null;
}

function Now({ o }: { o: Overview }) {
  const nothing = !['receive', 'arrivals', 'inspect', 'expected', 'demands', 'overdue', 'cases', 'confirm', 'low', 'going_back'].some((k) => (o[k as keyof Overview] as unknown[])?.length);
  return (
    <>
      {o.integrity!.length ? <Notice tone="danger" title="Records need attention">{o.integrity!.map((e) => <p key={e.id}>{e.summary}</p>)}</Notice> : null}
      {nothing ? <Section><Empty>Nothing is waiting. Goods you hold are under With me.</Empty></Section> : null}
      <Waiting items={[['receive', 'Confirm what you received', o.receive], ['confirm', 'Returns and use to check', o.confirm], ['inspect', 'To inspect or on hold', o.inspect], ['arrivals', 'Transfers to handle', o.arrivals], ['overdue', 'Overdue returns', o.overdue, true], ['cases', 'Open discrepancies', o.cases], ['demands', 'Requests not fully reserved', o.demands], ['expected', 'Open deliveries', o.expected], ['low', 'Running low', o.low], ['going_back', 'Must go back to their owner', o.going_back]]} />
      <Queue id="receive" title="Confirm what you received" rows={o.receive}>{(k) => <IssueRow key={k.id} x={k} showHolder={false} />}</Queue>
      <Queue id="confirm" title="Returns and use to check" rows={o.confirm}>{(k, i) => <RowLink key={`${k.id}${i}`} href={`/stock/issues/${k.id}`} emphasis refText={k.ref} title={`${unitName(k)}, ${qty(k.waiting_quantity, k.unit)}`} meta={<span>{k.waiting === 'return' ? 'Return from' : 'Used by'} {k.holder}</span>} right={<StateBadge kind="stock_closing" state="reported" />} />}</Queue>
      <Queue id="inspect" title="To inspect or on hold" rows={o.inspect}>{(u) => <UnitRow key={`${u.id}${u.status}${u.location_id}`} x={u} status={u.status} quantity={u.quantity} meta={<span>{u.place}</span>} />}</Queue>
      <Queue id="arrivals" title="Transfers to handle" rows={o.arrivals}>{(t) => <TransferRow key={t.id} x={t} />}</Queue>
      <Queue id="overdue" title="Overdue returns" rows={o.overdue}>{(k) => <IssueRow key={k.id} x={k} />}</Queue>
      <Queue id="cases" title="Open discrepancies" rows={o.cases}>{(c) => <CaseRow key={c.id} x={c} />}</Queue>
      <Queue id="demands" title="Requests not fully reserved" rows={o.demands}>{(d) => <DemandRow key={d.id} x={d} />}</Queue>
      <Queue id="expected" title="Open deliveries" rows={o.expected}>{(s) => <SupplyRow key={s.id} x={s} />}</Queue>
      <Queue id="low" title="Running low" rows={o.low}>{(i) => <RowLink key={i.id} href={`/stock/items/${i.id}`} refText={i.ref} title={i.name} meta={<span className="num">{qty(i.free)} free and {qty(i.incoming)} coming, reorder at {qty(i.reorder_at, i.unit)}</span>} right={<span className="num font-semibold">Suggest {qty(i.suggest, i.unit)}</span>} />}</Queue>
      <Queue id="going_back" title="Must go back to their owner" rows={o.going_back}>{(u) => <UnitRow key={u.id} x={u} meta={<span className={u.late ? 'num font-semibold text-danger' : 'num'}>{u.owner_name}, by {fmtDate(u.owner_due_on)}</span>} />}</Queue>
    </>
  );
}

function Items({ o, q }: { o: Overview; q: string }) {
  const hit = q.toLowerCase();
  const rows = o.items!.filter((i) => !hit || [i.name, i.ref, i.model, i.manufacturer, ...i.aliases].some((v) => v?.toLowerCase().includes(hit)));
  return (
    <>
      <form className="mb-4 flex gap-2" action="/stock" role="search"><input type="hidden" name="view" value="items" /><label htmlFor="stock-q" className="sr-only">Find an item</label><Input id="stock-q" name="q" defaultValue={q} placeholder="Name, model, maker or reference" /><Button type="submit" variant="secondary">Find</Button></form>
      {!q && rows.length > 3 ? <ChartCard title="What we keep" note="Items by kind" className="mb-5"><Bars unit={['item', 'items']} items={tally(rows.map((i) => CATEGORIES[i.category]), 7)} /></ChartCard> : null}
      <Section count={rows.length} title="Items"><List rows={rows} empty={q ? `No item matches “${q}”.` : 'No item is listed yet.'}>{(i) => <RowLink key={i.id} href={`/stock/items/${i.id}`} refText={`${i.ref} · ${CATEGORIES[i.category]}`} title={[i.name, i.model].filter(Boolean).join(' ')}
        meta={<><span className="num font-semibold text-ink">{qty(i.totals.free, i.unit)} free</span>{i.totals.reserved ? <span className="num">{qty(i.totals.reserved)} reserved</span> : null}{i.totals.on_hold ? <span className="num text-danger">{qty(i.totals.on_hold)} on hold</span> : null}{i.totals.issued ? <span className="num">{qty(i.totals.issued)} with people</span> : null}{i.places ? <span>{i.places}</span> : null}</>}
        right={i.state !== 'active' ? <StateBadge kind="stock_item" state={i.state} /> : undefined} />}</List></Section>
    </>
  );
}

