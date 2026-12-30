import type { FieldSpec } from '@/components/action';
import { fmtDate, fmtNumber, todayInCompanyTz } from '@/lib/format';
import type { Definition, OrderRow, WorkOrder, WorkshopChoices } from '@/lib/growth/types';
import { ORIGIN, ROUTE, options } from '@/lib/growth/words';
import { Do, rows } from '@/components/growth/shared';
import { check } from '@/components/contracts/shared';
import { note, pick, text } from '@/components/engineering/shared';
import { day, number, qty } from '@/components/stock/shared';
import { Meters } from '@/components/buying/meters';
import { RowLink, StateBadge } from '@/components/ui/display';

export function OrderLine({ o }: { o: OrderRow }) {
  const live = ['ready', 'released'].includes(o.state);
  return <RowLink href={`/workshop/orders/${o.id}`} refText={o.ref} title={`${o.item}${o.variant ? ` ${o.variant}` : ''}, ${qty(o.quantity, o.unit)}`} emphasis={live && (o.late || o.short > 0 || o.change)}
    meta={<><span>{o.workshop}, revision {o.revision}</span>{o.state === 'released' ? <span className="num">{fmtNumber(o.accepted) || '0'} accepted</span> : null}{o.short ? <span className="font-semibold text-danger">Material is missing</span> : null}{o.change ? <span className="font-semibold text-danger">Definition changed</span> : null}{Number(o.waiting) ? <span className="font-semibold text-ink">{fmtNumber(o.waiting)} to inspect</span> : null}{Number(o.held) ? <span className="text-danger">{fmtNumber(o.held)} on hold</span> : null}</>}
    right={<><StateBadge kind="ws_order" state={o.state} /><span className={o.late ? 'num font-semibold text-danger' : 'num text-muted'}>Due {fmtDate(o.due_on)}</span></>} />;
}

export function OrderButton({ c, o }: { c: WorkshopChoices; o?: WorkOrder }) {
  const f: FieldSpec[] = [
    pick('origin', 'Where the need comes from', options(ORIGIN), { required: true, defaultValue: o?.origin ?? 'project' }), pick('definition_id', 'What to make', c.definitions, { required: true, defaultValue: o?.definition_id ?? '', help: 'Only approved definitions are listed.' }), number('quantity', 'Quantity', o?.quantity),
    rows('lines', 'Where it goes', [{ name: 'project_id', label: 'Project', options: c.projects, optional: true }, { name: 'package_id', label: 'Work package', options: c.packages, optional: true }, { name: 'quantity', label: 'Quantity', type: 'number' }, { name: 'destination_id', label: 'Send to', options: c.places }, { name: 'needed_on', label: 'Needed on', type: 'date' }],
      { required: true, help: 'The quantities must add up to the whole order.', defaultRows: o?.lines.map((l) => ({ project_id: l.project_id ?? '', package_id: l.package_id ?? '', quantity: String(l.quantity), destination_id: l.destination_id, needed_on: l.needed_on })) ?? [{}] }),
    pick('workshop_id', 'Workshop', c.workshops, { required: true, defaultValue: o?.workshop_id ?? (c.workshops.length === 1 ? c.workshops[0].value : '') }), pick('cost_center_id', 'Cost center', c.cost_centers, { defaultValue: o?.cost_center_id ?? '' }), pick('engineer_id', 'Engineer who answers for it', c.engineers, { required: true, defaultValue: o?.engineer_id ?? '' }),
    { ...note('Why it is needed', true, 'reason'), defaultValue: o?.reason ?? '' }, pick('route', 'How to cover it', options(ROUTE), { required: true, defaultValue: o?.route ?? 'make' }), { ...note('Why this way', true, 'route_reason'), defaultValue: o?.route_reason ?? '' },
    { ...text('vendor', 'Other workshop', o?.vendor, { required: true }), showIf: { field: 'route', equals: 'subcontract' } }, day('starts_on', 'Planned start', o?.starts_on, { required: true }), day('due_on', 'Due', o?.due_on, { required: true }),
    { ...pick('charter_id', 'Approved internal project', c.projects, { required: true, defaultValue: o?.charter_id ?? '' }), showIf: { field: 'origin', equals: 'prototype' } }, pick('parent_id', 'Part of a larger order', c.orders.filter((x) => x.value !== o?.id), { defaultValue: o?.parent_id ?? '' }), check('may_split', 'The batch may be split over several days', { defaultValue: o?.may_split ?? true }),
    text('spend', 'Extra spending', o?.spend, { type: 'number', help: 'Leave empty when there is none. Finance decides too when there is an amount.' }), text('currency', 'Currency', o?.currency ?? 'ETB'), text('spend_ref', 'Reference of the budget', o?.spend_ref),
  ];
  return <Do op="workshop.order" kit="order" base={o ? { order_id: o.id } : undefined} label={o ? 'Change the order' : 'Plan an order'} variant={o ? undefined : 'primary'} title={o ? `Change ${o.ref}` : 'Plan an order'} redirectTo={o ? undefined : '/workshop/orders/{order_id}'} description="Nothing is made or taken from stock until the order is approved and released." fields={f} />;
}

export function DefinitionButton({ c, d, copy }: { c: WorkshopChoices; d?: Definition; copy?: boolean }) {
  const label = copy ? 'New revision' : d ? 'Change the heading' : 'Prepare a definition';
  return <Do op="workshop.definition" base={d ? { item_id: d.item_id, ...(copy ? { copy_id: d.id } : { definition_id: d.id }) } : undefined} label={label} title={label} variant={d ? undefined : 'primary'} redirectTo={d && !copy ? undefined : '/workshop/definitions/{definition_id}'} description={copy ? 'Materials, operations, tools and checks are copied. Orders in production keep the earlier revision.' : undefined} fields={[
    ...(d ? [] : [pick('item_id', 'Item that is made', c.items, { required: true })]), text('variant', 'Variant', d?.variant), text('revision', 'Revision', copy ? '' : d?.revision, { required: true, placeholder: 'A' }), pick('drawing_id', 'Drawing', c.documents, { required: true, defaultValue: d?.drawing_id ?? '', help: 'File the drawing in Documents first.' }), pick('test_id', 'Test instruction', c.documents, { defaultValue: d?.test_id ?? '' }),
    day('effective_from', 'Valid from', copy ? todayInCompanyTz() : d?.effective_from ?? todayInCompanyTz(), { required: true }), day('effective_until', 'Valid until', copy ? '' : d?.effective_until), { name: 'owner_id', label: 'Who answers for it', type: 'person', required: true, defaultValue: d?.owner_id ?? '' },
  ]} />;
}

export function OrderProgress({ o }: { o: WorkOrder }) {
  return <Meters whole={Number(o.quantity)} items={[{ label: 'Accepted', value: Number(o.accepted), text: `${fmtNumber(o.accepted) || '0'} of ${qty(o.quantity, o.unit)}` }]} />;
}
