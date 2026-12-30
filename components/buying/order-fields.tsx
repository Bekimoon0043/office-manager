import { TERM_KINDS, type Offer } from '@/lib/buying';
import { choose } from '@/lib/stock';
import type { FieldSpec } from '@/components/action';
import { note, pick, text } from '@/components/engineering/shared';
import { choices } from '@/components/buying/shared';
import { day, qty } from '@/components/stock/shared';

/** The order as it goes to Finance: who buys, what, when, where and in which payment steps. */
export async function orderFields(o: { project: string | null; offer: Offer; place?: string | null; deliverTo?: string }): Promise<FieldSpec[]> {
  const [buyers, places, people] = await Promise.all([choices('buyers', o.project), choices('places', o.project), choices('people')]);
  const lines = o.offer.lines.filter((l) => l.eligible);
  const abroad = { field: 'international', equals: true };
  return [
    { name: 'lines', label: 'What to order', type: 'rows', required: true, columns: [{ name: 'line', label: 'Offered', options: lines.map((l) => ({ value: l.id, label: `${l.model} for ${l.need}` })) }, { name: 'quantity', label: 'Quantity needed' }], defaultRows: lines.map((l) => ({ line: l.id, quantity: String(l.asked) })) },
    note('Why this offer', true, 'rationale'), pick('buyer_id', 'Buyer', buyers, { required: true, help: 'The buyer sends the order. Somebody else receives the goods.' }), day('promised_on', 'Agreed delivery', o.offer.arrives_on, { required: true }), pick('location_id', 'Place that receives the goods', places, { defaultValue: o.place ?? '' }), text('delivery_point', 'Delivery address', o.deliverTo),
    { name: 'terms', label: 'Payment steps, 100% in all', type: 'rows', required: true, columns: [{ name: 'name', label: 'Step' }, { name: 'kind', label: 'When', options: choose(TERM_KINDS) }, { name: 'percent', label: 'Percent' }, { name: 'condition', label: 'Condition', optional: true }], defaultRows: [{ name: 'After acceptance', kind: 'receipt', percent: '100' }] },
    text('surplus_reason', 'If more is bought than needed: who pays and where it is kept', '', { help: lines.some((l) => Number(l.must_buy) > Number(l.asked)) ? `Needed here: ${lines.filter((l) => Number(l.must_buy) > Number(l.asked)).map((l) => `${qty(l.must_buy, l.unit)} for ${qty(l.asked)}`).join('; ')}.` : undefined }),
    text('estimate_note', 'If a cost is unknown: how it was estimated', '', { type: 'textarea' }), text('estimate_limit', 'Highest total with that cost', '', { type: 'number' }), pick('estimate_owner', 'Who finds out the real cost', people),
    { name: 'factory_check', label: 'Inspect at the factory before it ships', type: 'checkbox' }, { name: 'needs_signature', label: 'It needs a signed order', type: 'checkbox' }, { name: 'international', label: 'It comes from abroad', type: 'checkbox' },
    { ...pick('coordinator_id', 'Coordinator', people, { required: true }), showIf: abroad }, { ...pick('backup_id', 'Backup coordinator', people, { required: true }), showIf: abroad }, { ...text('delivery_term', 'Delivery term', '', { required: true, help: 'With the named place and edition, for example FOB Ningbo, Incoterms 2020.' }), showIf: abroad },
  ];
}
