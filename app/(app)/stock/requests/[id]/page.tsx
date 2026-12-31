import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDate, fmtDateTime, todayInCompanyTz } from '@/lib/format';
import { read } from '@/lib/core/queries';
import type { DemandDetail } from '@/lib/stock';
import { Action, type Option } from '@/components/action';
import { History } from '@/components/decision';
import { LINK, note, pick } from '@/components/engineering/shared';
import { choices, day, isId, issueFields, List, number, qty } from '@/components/stock/shared';
import { Badge, Empty, Facts, PageHeader, Section, Split, StateBadge } from '@/components/ui/display';
import { StepPanel } from '@/components/buying/steps';
import { Meters } from '@/components/buying/meters';

export const metadata = { title: 'Stock request' };

export default async function RequestPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = isId(id) ? await read<DemandDetail | null>('get_stock_demand', { p_id: id }) : null;
  if (!d) notFound();
  const { demand: x, can } = d;
  const live = x.state === 'open' || x.state === 'covered';
  const mayReserve = live && x.uncovered > 0 ? d.available.filter((a) => a.mine && a.batches.length && !a.other_project) : [];
  const giving = d.reservations.filter((r) => r.can_issue && r.open_quantity > 0);
  const [people, places] = giving.length ? await Promise.all([choices('people'), choices('places')]) : [[], []];
  const stock = new Map<string, Option[]>(await Promise.all([...new Set(giving.map((r) => r.location_id))].map(async (l): Promise<[string, Option[]]> => [l, await choices('stock_at', l)])));
  const total = d.available.filter((a) => !a.other_project).reduce((s, a) => s + a.free, 0);
  const step = !live ? 'This request is settled.' : x.uncovered > 0 ? (total > 0 ? `${qty(x.uncovered, x.unit)} not reserved yet. ${qty(Math.min(total, x.uncovered), x.unit)} can come from stock.` : `${qty(x.uncovered, x.unit)} are not in stock and must be bought.`) : giving.length ? 'Everything is reserved. Give it out.' : 'Everything is reserved. The custodian gives it out.';
  return (
    <>
      <PageHeader back={{ href: '/stock?view=requests', label: 'Requests' }} kicker={<><span className="num">{x.ref}</span> · {x.project}</>} title={`${x.item}, ${qty(x.quantity, x.unit)}`} state={<><StateBadge kind="stock_record" state={x.state} />{x.late ? <Badge tone="danger">Late</Badge> : null}</>} />
      <StepPanel text={mayReserve.length ? `${step} Reserve them.` : step} idle={!live} mine={mayReserve.length > 0 || (giving.length > 0 && x.uncovered <= 0)} to={!mayReserve.length && x.uncovered <= 0 && giving.length > 0 && { href: '#reserved', label: 'Go to the reserved goods' }}>
        {mayReserve.map((a) => <Action key={a.location_id} label={`Reserve at ${a.place}`} variant="primary" operation="demand.reserve" base={{ demand_id: x.id, location_id: a.location_id }} description={`${qty(a.free, x.unit)} free at ${a.place}. Reserved goods cannot be promised to anyone else.`} fields={[pick('batch_id', 'Which goods', a.batches, { required: x.one_piece || x.tracking === 'serial', help: x.one_piece ? 'One piece must be long enough.' : 'Empty means any accepted goods here.' }), number('quantity', `Quantity (${x.unit})`, x.tracking === 'serial' ? 1 : Math.min(a.free, x.uncovered))]} />)}
        {can.cancel ? <Action label="Cancel the request" operation="demand.cancel" base={{ demand_id: x.id }} description="Reserved goods become free again." fields={[note('Reason', true, 'reason')]} /> : null}
      </StepPanel>
      <Split side={<>
        <Section title="Details" className="mb-5"><Facts items={[['Item', <Link key="i" className={LINK} href={`/stock/items/${x.item_id}`}>{x.item}</Link>], ['Project', x.project_open && x.project_id ? <Link key="p" className={LINK} href={`/projects/${x.project_id}/stock`}>{x.project}</Link> : x.project], ['Asked in', d.need ? d.need.readable ? <Link key="n" className={LINK} href={`/purchasing/requests/${d.need.request_id}`}>Purchase request {d.need.ref}</Link> : `Purchase request ${d.need.ref}` : null], ['Work package', x.package], ['Needed on', fmtDate(x.needed_on)], ['What it is for', x.use], ['One unbroken piece', x.one_piece ? 'Yes' : null], ['Deliver to', x.destination], ['Requested by', x.requested_by], ['Reserved', qty(x.covered, x.unit)], ['Not reserved', x.uncovered > 0 ? qty(x.uncovered, x.unit) : null]]} /></Section>
        <Section title="History" count={d.history.length}><History events={d.history} /></Section>
      </>}>
        <Section id="reserved" title="Reserved" count={d.reservations.length} className="mb-5"><Meters whole={Number(x.quantity)} items={[{ label: 'Reserved', value: Number(x.covered), text: `${qty(x.covered)} of ${qty(x.quantity, x.unit)}`, tone: 'ok' }]} />{d.reservations.length ? d.reservations.map((r) => {
          const goods = r.batch_id ? (stock.get(r.location_id) ?? []).filter((o) => o.value === r.batch_id) : (stock.get(r.location_id) ?? []).filter((o) => o.label.startsWith(x.item));
          return (
            <div key={r.id} className="border-b border-rule px-4 py-3 text-sm">
              <p><span className="num font-semibold">{qty(r.quantity, x.unit)}</span> at <Link className={LINK} href={`/stock/places/${r.location_id}`}>{r.place}</Link>{r.batch ? <span className="num"> · {r.batch}</span> : null}</p>
              <p className="text-muted">{r.confirmed_by_name}, <span className="num">{fmtDateTime(r.confirmed_at)}</span> · {r.open_quantity > 0 ? `${qty(r.open_quantity, x.unit)} still to give out` : r.used_quantity > 0 ? 'given out or transferred' : 'released'}</p>
              {r.open_quantity > 0 ? <div className="mt-2 flex flex-wrap gap-2 empty:hidden">
                {r.can_issue && goods.length ? <Action label="Give out" variant="primary" size="sm" operation="issue.send" base={{ location_id: r.location_id, reservation_id: r.id, project_id: x.project_id, package_id: x.package_id ?? undefined }} redirectTo="/stock/issues/{issue_id}" fields={issueFields({ quantity: x.tracking === 'serial' ? 1 : r.open_quantity, unit: x.unit, today: todayInCompanyTz(), projects: [], holders: people, batches: goods, fixedProject: x.project_id })} /> : null}
                {r.can_issue && goods.length ? <Action label="Transfer to another place" size="sm" operation="transfer.request" base={{ from_location_id: r.location_id, reservation_id: r.id }} redirectTo="/stock/transfers/{transfer_id}" description="The goods stay reserved for this request." fields={[pick('to_location_id', 'To', places.filter((p) => p.value !== r.location_id), { required: true, defaultValue: x.destination_id ?? '' }), { name: 'lines', label: 'Goods', type: 'rows', required: true, defaultRows: goods.length === 1 ? [{ batch_id: goods[0].value, quantity: String(r.open_quantity) }] : undefined, columns: [{ name: 'batch_id', label: 'Which goods', options: goods }, { name: 'quantity', label: 'Quantity' }] }, day('expected_on', 'Arrives on', '', { required: true }), note('Why', true, 'reason')]} /> : null}
                {r.can_release ? <Action label="Release" size="sm" operation="demand.release" base={{ reservation_id: r.id }} fields={[number('quantity', `Quantity (${x.unit})`, r.open_quantity), note('Reason', true, 'reason')]} /> : null}
              </div> : null}
            </div>
          );
        }) : <Empty>Nothing is reserved yet.</Empty>}</Section>
        {live ? <Section title="In stock now" count={d.available.length} className="mb-5"><List rows={d.available} empty="None is in stock.">{(a) => <div key={a.location_id} className="flex flex-wrap items-start justify-between gap-3 border-b border-rule px-4 py-3 text-sm"><span><Link className={LINK} href={`/stock/places/${a.location_id}`}>{a.place}</Link><span className="text-muted"> · {a.custodian}{a.other_project ? ' · held by another project, needs a transfer' : ''}</span></span><span className="num font-semibold">{qty(a.free, x.unit)} free</span></div>}</List></Section> : null}
        {live && d.incoming.length ? <Section title="Coming" count={d.incoming.length} className="mb-5">{d.incoming.map((s) => <div key={s.ref} className="flex flex-wrap items-start justify-between gap-3 border-b border-rule px-4 py-3 text-sm"><span className="num">{s.ref}{s.mine ? ' · for this project' : ' · company stock'}</span><span className={s.in_time === false ? 'num font-semibold text-danger' : 'num'}>{qty(s.undelivered, x.unit)}{s.expected_on ? `, expected ${fmtDate(s.expected_on)}${s.in_time === false ? ', too late' : ''}` : ', no date'}</span></div>)}<p className="px-4 py-3 text-sm text-muted">Expected goods are not counted as reserved.</p></Section> : null}
      </Split>
    </>
  );
}
