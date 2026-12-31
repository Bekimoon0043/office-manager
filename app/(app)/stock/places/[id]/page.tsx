import Link from 'next/link';
import { notFound } from 'next/navigation';
import { projectOptions } from '@/lib/data';
import { fmtDate } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { PLACE_KINDS, choose, type PlaceDetail } from '@/lib/stock';
import type { Option } from '@/components/action';
import { Action } from '@/components/action';
import { History } from '@/components/decision';
import { LINK, note, pick, text } from '@/components/engineering/shared';
import { choices, day, isId, List, Moves, qty, UnitRow } from '@/components/stock/shared';
import { Badge, Facts, Notice, PageHeader, Section, Split } from '@/components/ui/display';

export const metadata = { title: 'Place' };

export default async function PlacePage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = isId(id) ? await read<PlaceDetail | null>('get_stock_place', { p_id: id }) : null;
  if (!d) notFound();
  const { place: l, can } = d;
  const none: Option[] = [];
  const [stock, places, keepers, projects] = await Promise.all([can.keeper ? choices('stock_at', l.id) : none, can.keeper ? choices('places') : none, can.edit ? choices('keepers', l.project_id) : none, can.edit ? projectOptions() : []]);
  return (
    <>
      <div>
        <PageHeader back={{ href: '/stock?view=places', label: 'Places' }} kicker={<><span className="num">{l.ref}</span> · {PLACE_KINDS[l.kind]}</>} title={l.name} actions={<>
          {!l.is_active ? <Badge>Closed</Badge> : null}
          {can.keeper && stock.length ? <Action label="Transfer goods" variant="primary" operation="transfer.request" base={{ from_location_id: l.id }} redirectTo="/stock/transfers/{transfer_id}" description="The project owner agrees when a project store is involved. A move between projects also needs finance." fields={[pick('to_location_id', 'To', places.filter((p) => p.value !== l.id), { required: true }), { name: 'lines', label: 'Goods', type: 'rows', required: true, help: 'Reserved goods are transferred from the request.', columns: [{ name: 'batch_id', label: 'Which goods', options: stock }, { name: 'quantity', label: 'Quantity' }] }, day('expected_on', 'Arrives on', '', { required: true }), note('Why', true, 'reason'), text('contact', 'Carrier or driver', '')]} /> : null}
          {can.edit ? <Action label="Edit" operation="stock.place" base={{ location_id: l.id }} fields={[text('name', 'Name', l.name, { required: true }), pick('kind', 'Kind', choose(PLACE_KINDS), { required: true, defaultValue: l.kind }), pick('project_id', 'Project', projects, { defaultValue: l.project_id ?? '' }), pick('custodian_id', 'Custodian', keepers, { required: true, defaultValue: l.custodian_id }), pick('backup_id', 'Backup', keepers, { defaultValue: l.backup_id ?? '' }), text('address', 'Address', l.address), { name: 'is_active', label: 'In use', type: 'checkbox', defaultValue: l.is_active }]} /> : null}
        </>} />
        {l.is_active && !l.covered ? <Notice tone="danger" title="Nobody can act as custodian here">{l.custodian} does not hold an active custodian role. Name another person.</Notice> : null}
      </div>
      <Split side={<>
        <Section title="Details" className="mb-5"><Facts items={[['Custodian', l.custodian], ['Backup', l.backup], ['Project', l.project_id && d.full ? <Link key="p" className={LINK} href={`/projects/${l.project_id}/stock`}>{l.project}</Link> : l.project], ['Address', l.address]]} /></Section>
        {d.reservations.length ? <Section title="Reserved here" count={d.reservations.length} className="mb-5">{d.reservations.map((r) => <div key={r.id} className="flex flex-wrap items-start justify-between gap-3 border-b border-rule px-4 py-3 text-sm"><span>{r.readable ? <Link className={LINK} href={`/stock/requests/${r.demand_id}`}>{r.ref}</Link> : r.ref} · {r.item} · {r.project}</span><span className="num">{qty(r.quantity, r.unit)}, needed {fmtDate(r.needed_on)}</span></div>)}</Section> : null}
        {d.full ? <Section title="History" count={d.history.length}><History events={d.history} /></Section> : null}
      </>}>
        <Section title="Free to use" count={d.free.length} className="mb-5"><List rows={d.free} empty="Nothing accepted is stored here.">{(f) => <div key={f.id} className="flex flex-wrap items-start justify-between gap-3 border-b border-rule px-4 py-3 text-sm"><Link className={LINK} href={`/stock/items/${f.id}`}>{f.name}</Link><span className="num"><span className="font-semibold">{qty(f.free, f.unit)}</span>{f.reserved ? <span className="text-muted"> · {qty(f.reserved)} reserved</span> : null}</span></div>}</List></Section>
        <Section title="Stored here" count={d.goods.length} className="mb-5"><List rows={d.goods} empty="This place is empty.">{(g) => <UnitRow key={`${g.id}${g.status}`} x={g} status={g.status} quantity={g.quantity} />}</List></Section>
        {d.full ? <Section title="Movements" count={d.moves.length} className="mb-5"><Moves rows={d.moves} /></Section> : null}
      </Split>
    </>
  );
}
