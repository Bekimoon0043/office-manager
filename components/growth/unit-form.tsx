import type { Option } from '@/components/action';
import type { GrowthHome, GrowthUnit } from '@/lib/growth/types';
import { UNIT_KIND, options } from '@/lib/growth/words';
import { Do } from '@/components/growth/shared';
import { person } from '@/components/contracts/shared';
import { note, pick, text } from '@/components/engineering/shared';

/** Adds a place or unit, or changes one. Each kind asks only for what it needs. */
export function UnitButton({ wide, places, units, u }: { wide?: boolean; places: Option[]; units: GrowthHome['units']; u?: GrowthUnit }) {
  const only = (kind: string) => (u ? {} : { showIf: { field: 'kind', equals: kind } }), is = (kind: string) => !u || u.kind === kind;
  const parents = units.filter((x) => x.kind === 'location' && x.state !== 'closed').map((x) => ({ value: x.id, label: x.name }));
  return (
    <Do op="growth.unit" base={u ? { unit_id: u.id } : undefined} label={u ? 'Change' : 'Add a place or unit'} title={u ? `Change ${u.name}` : 'Add a place or unit'} variant={u ? undefined : 'primary'} redirectTo={u ? undefined : '/growth/units/{unit_id}'}
      description={u ? undefined : 'It stays closed until every setup step is checked and management opens it.'} fields={[
        ...(u ? [] : [pick('kind', 'What are you adding', options(UNIT_KIND, wide ? undefined : ['location', 'work_center', 'cost_center']), { required: true, defaultValue: 'location' })]), text('name', 'Name', u?.name, { required: true }),
        ...(is('location') ? [{ ...pick('location_id', 'Its place in Stock', places, { required: true, help: 'Register the place in Stock first.', defaultValue: u?.location_id ?? '' }), ...only('location') }] : []),
        ...(is('work_center') ? [{ ...pick('parent_id', 'Belongs to', parents, { required: true, defaultValue: u?.parent_id ?? '' }), ...only('work_center') }, { ...text('capability', 'What it can do', u?.capability, { required: true, placeholder: 'Welding' }), ...only('work_center') },
          { ...text('shift_starts', 'The shift starts at', u?.shift_starts?.slice(0, 5) ?? '08:00', { required: true, help: 'Hours and minutes, for example 08:00.' }), ...only('work_center') }, { ...text('shift_minutes', 'Working minutes in one day', u?.shift_minutes ?? 480, { type: 'number', required: true }), ...only('work_center') }] : []),
        person('lead_id', 'Lead', u?.lead_id), person('alternate_id', 'Alternate', u?.alternate_id, { required: false }), { ...note('What it is for', true, 'purpose'), defaultValue: u?.purpose ?? '' },
        ...(is('cost_center') ? [{ ...text('finance_map', 'How Finance books it', u?.finance_map, { required: true, help: 'Agreed with Finance.' }), ...only('cost_center') }] : []),
        ...(is('business_unit') ? [{ ...note('What it may decide alone', true, 'limits'), defaultValue: u?.limits ?? '', ...only('business_unit') }, { ...text('reporting', 'Reports to', u?.reporting, { required: true }), ...only('business_unit') }] : []),
      ]} />
  );
}
