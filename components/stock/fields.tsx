import { CATEGORIES, TRACKING, choose, type ItemDetail } from '@/lib/stock';
import type { FieldSpec, Option } from '@/components/action';
import { pick, text } from '@/components/engineering/shared';
import { paper } from '@/components/stock/shared';

/** One definition of an item: what it is, how it is counted and what it needs before use. */
export function itemFields(items: Option[], v?: ItemDetail['item']): FieldSpec[] {
  return [
    text('name', 'Name', v?.name, { required: true }), pick('category', 'Kind', choose(CATEGORIES), { required: true, defaultValue: v?.category ?? '' }), text('manufacturer', 'Maker', v?.manufacturer), text('model', 'Model', v?.model), text('grade', 'Grade or size', v?.grade), text('specification', 'Specification', v?.specification, { type: 'textarea' }),
    pick('tracking', 'How it is counted', choose(TRACKING), { required: true, defaultValue: v?.tracking ?? '' }), text('unit', 'Unit', v?.unit, { required: true, help: 'For example piece, m or kg.' }), { name: 'whole_units', label: 'Only whole units', type: 'checkbox', defaultValue: v?.whole_units ?? true, help: 'Clear this for metres, litres or kilograms.' },
    text('order_unit', 'Unit used when ordering', v?.order_unit, { help: 'Only if it differs, for example box.' }), text('order_ratio', 'Units in one ordering unit', v?.order_ratio, { type: 'number' }), text('pack_size', 'Pack size', v?.pack_size, { type: 'number' }),
    { name: 'aliases', label: 'Other names, one per line', type: 'lines', defaultValue: v?.aliases.join('\n') ?? '' }, { name: 'parts', label: 'Parts that belong to it, one per line', type: 'lines', defaultValue: v?.parts.join('\n') ?? '', help: 'For a kit: checked at every return.' },
    { name: 'technical', label: 'An engineer inspects it on arrival', type: 'checkbox', defaultValue: v?.technical ?? true }, { name: 'needs_expiry', label: 'It has an expiry date', type: 'checkbox', defaultValue: v?.needs_expiry ?? false }, { name: 'needs_calibration', label: 'It must be calibrated', type: 'checkbox', defaultValue: v?.needs_calibration ?? false }, { name: 'needs_certificate', label: 'Every batch needs a certificate', type: 'checkbox', defaultValue: v?.needs_certificate ?? false },
    pick('alternative_of_id', 'Possible substitute for', items.filter((o) => o.value !== v?.id), { defaultValue: v?.alternative_of_id ?? '', help: 'A substitute still needs technical approval for each project.' }), paper('Data sheet'),
  ];
}
