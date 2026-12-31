import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDate } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { CATEGORIES, TRACKING, type ItemDetail } from '@/lib/stock';
import { Action } from '@/components/action';
import { GateList, History } from '@/components/decision';
import { DocRef, LINK, note, pick } from '@/components/engineering/shared';
import { itemFields } from '@/components/stock/fields';
import { choices, Figures, isId, List, number, placeText, qty } from '@/components/stock/shared';
import { Facts, Notice, PageHeader, RowLink, Section, Split, StateBadge } from '@/components/ui/display';
import { StepPanel } from '@/components/buying/steps';

export const metadata = { title: 'Stock item' };

export default async function ItemPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = isId(id) ? await read<ItemDetail | null>('get_stock_item', { p_id: id }) : null;
  if (!d) notFound();
  const { item: i, totals: t, can, reorder: r, review } = d;
  const items = can.edit || can.retire ? await choices('items') : [];
  const step = i.state === 'provisional' ? 'Complete the description and send it to the reviewer. It cannot be used yet.' : i.state === 'review' ? 'A reviewer checks that this item is new and clearly described.' : null;
  const other = (x: { id: string; ref: string; name: string } | null) => (x ? <Link className={LINK} href={`/stock/items/${x.id}`}>{x.name} ({x.ref})</Link> : null);
  return (
    <>
      <div>
        <PageHeader back={{ href: '/stock?view=items', label: 'Items' }} kicker={<><span className="num">{i.ref}</span> · {CATEGORIES[i.category]}</>} title={[i.name, i.model].filter(Boolean).join(' ')} state={<StateBadge kind="stock_item" state={i.state} />} />
        {i.state === 'provisional' && i.decision_note ? <Notice tone="danger" title="Returned by the reviewer">{i.decision_note}</Notice> : null}
        {i.state === 'retired' ? <Notice title="This item is retired">{i.retired_reason} {i.replaced_by ? <>Use {other(i.replaced_by)}.</> : null}</Notice> : null}
        {d.similar.length ? <Notice tone="warn" title="A similar item already exists">{d.similar.map((s) => <p key={s.id}>{other(s)}</p>)}</Notice> : null}
      </div>
      <StepPanel text={step ?? (i.state === 'retired' ? null : 'This item can be ordered, received and used.')} reviews={[review]} decide="Check that this item is new and clearly described, then decide." wait={step} idle={!step} mine={can.submit}>
        {can.submit ? <Action label="Send to the reviewer" variant="primary" operation="item.submit" base={{ item_id: i.id }} confirm="The reviewer compares it with the items that already exist." fields={d.similar.length ? [note('How it differs from the similar item', true, 'difference')] : []} /> : null}
        {can.edit ? <Action label="Edit" operation="item.save" base={{ item_id: i.id }} fields={itemFields(items, i)} /> : null}
        {can.levels ? <Action label="Set the reorder level" operation="item.levels" base={{ item_id: i.id }} description="Stock is suggested for reorder when free and incoming quantities fall to this level. Nothing is ordered by itself." fields={[number('reorder_at', `Reorder at (${i.unit})`, i.reorder_at, { required: false }), number('target', `Fill up to (${i.unit})`, i.target, { required: false }), number('pack_size', 'Pack size', i.pack_size, { required: false }), number('lead_days', 'Delivery time in days', i.lead_days, { required: false })]} /> : null}
        {can.retire ? <Action label="Retire" operation="item.retire" base={{ item_id: i.id }} description="No new stock can be ordered under it. Existing stock and history stay." fields={[note('Reason', true, 'reason'), pick('replaced_by_id', 'Use this instead', items.filter((x) => x.value !== i.id))]} /> : null}
      </StepPanel>
      <Figures items={[[`free (${i.unit})`, qty(t.free)], ['reserved', qty(t.reserved)], ['to inspect or on hold', qty(t.on_hold), t.on_hold > 0], ['with people', qty(t.issued)], ['on the way between places', qty(t.on_the_way)], ['away for repair', qty(t.repair)], ['installed', qty(t.installed)], ['still to be delivered', qty(t.incoming)]]} />
      {r ? <div><Notice tone={r.low ? 'warn' : 'info'} title={r.low ? `Order ${qty(r.suggest, i.unit)}` : 'Enough in stock'}>{qty(r.free)} free in company stores and {qty(r.incoming)} coming for company stock. Reorder at {qty(r.reorder_at)}{r.target ? `, fill up to ${qty(r.target)}` : ''}{r.pack_size ? `, in packs of ${qty(r.pack_size)}` : ''}{r.lead_days ? `. Delivery takes about ${r.lead_days} days` : ''}. Stock held for one project is not counted.</Notice></div> : null}
      <Split side={<>
        <Section title="Description" className="mb-5"><Facts items={[['Maker', i.manufacturer], ['Model', i.model], ['Grade or size', i.grade], ['Specification', i.specification], ['Counted', TRACKING[i.tracking]], ['Unit', i.unit], ['Ordered in', i.order_unit ? `${i.order_unit}, ${qty(i.order_ratio, i.unit)} each` : null], ['Other names', i.aliases.join(', ')], ['Parts', i.parts.join(', ')], ['On arrival', i.technical ? 'An engineer inspects it' : 'A custodian checks it in'], ['Needs', [i.needs_expiry && 'an expiry date', i.needs_calibration && 'calibration', i.needs_certificate && 'a certificate for each batch'].filter(Boolean).join(', ')], ['Possible substitute for', other(i.alternative_of)], ['Data sheet', i.document ? <DocRef key="d" doc={i.document} files /> : null], ['Added by', i.created_by_name]]} /></Section>
        <Section title="History" count={d.history.length}><History events={d.history} /></Section>
      </>}>
        {review && review.request.state === 'open' ? <Section id="decision" title="To decide" className="mb-5"><GateList approval={review} /></Section> : null}
        <Section title="Where it is" count={d.places.length} className="mb-5"><List rows={d.places} empty="Nothing is in a store.">{(p) => <RowLink key={p.id} href={`/stock/places/${p.id}`} title={p.name} meta={<><span>Kept by {p.custodian}</span>{p.project ? <span className="num">{p.project}</span> : null}</>} right={<><span className="num font-semibold">{qty(p.free, i.unit)} free</span><span className="num text-muted">{qty(p.accepted)} accepted, {qty(p.reserved)} reserved{p.on_hold ? `, ${qty(p.on_hold)} on hold` : ''}</span></>} />}</List></Section>
        {d.reservations.length ? <Section title="Reserved for" count={d.reservations.length} className="mb-5">{d.reservations.map((x, n) => <div key={n} className="flex flex-wrap items-start justify-between gap-3 border-b border-rule px-4 py-3 text-sm"><span>{x.demand_id ? <Link className={LINK} href={`/stock/requests/${x.demand_id}`}>{x.for}</Link> : 'Another project'}<span className="text-muted"> · {x.place}</span></span><span className="num">{qty(x.quantity, i.unit)}, needed {fmtDate(x.needed_on)}</span></div>)}</Section> : null}
        {d.incoming.length ? <Section title="Coming" count={d.incoming.length} className="mb-5">{d.incoming.map((x) => <div key={x.ref} className="flex flex-wrap items-start justify-between gap-3 border-b border-rule px-4 py-3 text-sm"><span>{x.id ? <Link className={LINK} href={`/stock/supplies/${x.id}`}>{x.ref}</Link> : <span className="num">{x.ref}</span>}<span className="text-muted"> · {x.place}{x.allocated ? ' · for one project' : ''}</span></span><span className="num">{qty(x.undelivered, i.unit)}{x.expected_on ? `, expected ${fmtDate(x.expected_on)}` : ''}</span></div>)}</Section> : null}
        <Section title={i.tracking === 'serial' ? 'Units' : 'Lots and pieces'} count={d.units.length} className="mb-5"><List rows={d.units} empty="No unit is in our care.">{(u) => <RowLink key={u.id} href={`/stock/units/${u.id}`} emphasis={Boolean(u.held_by)} refText={u.ref} title={u.serial ?? u.lot_no ?? 'No serial number'} meta={<>{u.places.map((p, n) => <span key={n}><span className="num">{i.tracking === 'serial' ? '' : `${qty(p.quantity, i.unit)} `}</span>{placeText(p)}</span>)}{u.held_by ? <span className="font-semibold text-danger">{u.held_by}</span> : null}</>} right={u.places.length === 1 ? <StateBadge kind="stock_status" state={u.places[0].status} /> : undefined} />}</List></Section>
      </Split>
    </>
  );
}
