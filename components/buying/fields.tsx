import { MODES, SUPPLIER_KINDS, type ShipmentDetail, type SupplierDetail } from '@/lib/buying';
import { choose } from '@/lib/stock';
import type { FieldSpec } from '@/components/action';
import { pick, text } from '@/components/engineering/shared';
import { choices, YES } from '@/components/buying/shared';
import { day } from '@/components/stock/shared';

export async function supplierFields(s?: SupplierDetail['supplier']): Promise<FieldSpec[]> {
  const others = (await choices('suppliers')).filter((x) => x.value !== s?.id);
  return [
    text('legal_name', 'Registered name', s?.legal_name, { required: true }), text('trading_name', 'Trading name', s?.trading_name), text('original_name', 'Name in its own language', s?.original_name), pick('kind', 'Kind', choose(SUPPLIER_KINDS), { required: true, defaultValue: s?.kind ?? '' }),
    text('country', 'Country', s?.country), text('contact', 'Contact', s?.contact, { type: 'textarea', help: 'Name, telephone and email.' }), text('products', 'What it supplies', s?.products), text('warranty_note', 'Usual warranty', s?.warranty_note), pick('related_to', 'Belongs to the same group as', others, { defaultValue: s?.related_to ?? '', help: 'Offers of one group count as one.' }),
    ...(s ? [{ name: 'is_active', label: 'May be asked for offers', type: 'checkbox', defaultValue: s.is_active } as FieldSpec] : []),
  ];
}

export async function shipmentFields(d?: ShipmentDetail): Promise<FieldSpec[]> {
  const [lines, people] = await Promise.all([choices('shippable', d?.shipment.id), choices('people')]);
  const s = d?.shipment;
  const known = new Set(lines.map((l) => l.value));
  const extra = (d?.lots ?? []).filter((l) => !known.has(l.line_id)).map((l) => ({ value: l.line_id, label: `${l.po_no} ${l.supplier}: ${l.what}` }));
  const n = (v: number | null) => (v === null ? '' : String(v));
  return [
    text('title', 'Title', s?.title, { required: true }), pick('mode', 'Transport', choose(MODES), { required: true, defaultValue: s?.mode ?? '' }), text('origin', 'From', s?.origin, { required: true }), text('destination', 'To', s?.destination, { required: true }), ...(s ? [] : [day('planned_on', 'Planned arrival', '', { required: true })]),
    { name: 'lots', label: 'Goods on this shipment', type: 'rows', required: true, columns: [{ name: 'line', label: 'Order line', options: [...lines, ...extra] }, { name: 'quantity', label: 'Quantity' }, { name: 'marks', label: 'Package marks' }, { name: 'packages', label: 'Packages', optional: true }, { name: 'gross_kg', label: 'Gross weight (kg)', optional: true }, { name: 'net_kg', label: 'Net weight (kg)', optional: true }, { name: 'volume_m3', label: 'Volume (m³)', optional: true }, { name: 'handling', label: 'Handling', optional: true }, { name: 'replacement', label: 'Replaces rejected goods', options: YES, optional: true }],
      defaultRows: d?.lots.map((l) => ({ line: l.line_id, quantity: String(l.quantity), marks: l.marks, packages: n(l.packages), gross_kg: n(l.gross_kg), net_kg: n(l.net_kg), volume_m3: n(l.volume_m3), handling: l.handling ?? '', replacement: l.replacement ? 'true' : '' })) },
    pick('coordinator_id', 'Coordinator', people, { required: true, defaultValue: s?.coordinator_id ?? '', help: 'Releases the shipment and follows it.' }), pick('backup_id', 'Backup', people, { defaultValue: s?.backup_id ?? '' }), pick('processor_id', 'Processor', people, { defaultValue: s?.processor_id ?? '', help: 'Handles papers and customs.' }), text('forwarder', 'Forwarder', s?.forwarder), text('carrier_ref', 'Transport reference', s?.carrier_ref),
  ];
}
