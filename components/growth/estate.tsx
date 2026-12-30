import Link from 'next/link';
import type { Option } from '@/components/action';
import { cn } from '@/lib/utils';
import type { EstateHome, EstateUnit } from '@/lib/growth/types';
import { Do } from '@/components/growth/shared';
import { note, pick, text } from '@/components/engineering/shared';
import { StateBadge } from '@/components/ui/display';

export const unitName = (u: { building: string; code: string }) => `${u.building}, ${u.code}`;

export function UnitForm({ projects, documents, u }: { projects?: Option[]; documents: Option[]; u?: EstateUnit }) {
  return <Do op="estate.unit" base={u ? { unit_id: u.id } : undefined} label={u ? 'Change' : 'Add a unit'} title={u ? `Change ${unitName(u)}` : 'Add a unit'} variant={u ? undefined : 'primary'} redirectTo={u ? undefined : '/estate/{unit_id}'} description={u ? 'While somebody holds the unit, its drawing changes only through a change request.' : undefined} fields={[
    ...(u ? [] : [pick('project_id', 'Project', projects ?? [], { required: true })]), text('building', 'Building', u?.building, { required: true }), text('floor', 'Floor', u?.floor, { required: true }), text('code', 'Code', u?.code, { required: true }), text('label', 'Name', u?.label), pick('kind', 'Kind', [{ value: 'unit', label: 'Unit that is sold or leased' }, { value: 'shared', label: 'Shared area' }], { required: true, defaultValue: u?.kind ?? 'unit' }),
    text('area', 'Area (m²)', u?.area, { type: 'number' }), text('area_basis', 'How the area was measured', u?.area_basis, { required: true }), { ...text('shared_with', 'Shared by', u?.shared_with), showIf: { field: 'kind', equals: 'shared' } }, pick('drawing_id', 'Approved drawing', documents, { required: true, defaultValue: u?.drawing_id ?? '', help: 'File it with the project first.' }), ...(u ? [note('Why it changes', true, 'reason')] : []),
  ]} />;
}

type Cell = EstateHome['units'][number];
/** Every building as its floors, highest first. The state is written on each unit, never shown by color alone. */
export function Building({ units }: { units: Cell[] }) {
  const floors = [...new Set(units.map((u) => u.floor))].sort((a, b) => b.localeCompare(a, 'en', { numeric: true }));
  return (
    <div className="divide-y divide-rule">{floors.map((f) => (
      <div key={f} className="grid gap-2 px-4 py-3 sm:grid-cols-[6rem_1fr] sm:px-5"><p className="pt-1 text-sm font-medium text-muted">Floor {f}</p>
        <ul className="grid grid-cols-[repeat(auto-fill,minmax(10.5rem,1fr))] gap-2">{units.filter((u) => u.floor === f).sort((a, b) => a.code.localeCompare(b.code, 'en', { numeric: true })).map((u) => <li key={u.id}>
          <Link href={`/estate/${u.id}`} className={cn('flex h-full min-h-16 flex-col justify-between gap-1.5 rounded-md border border-rule p-2.5 text-sm hover:border-brand', u.kind === 'shared' ? 'bg-sunken' : 'bg-raised')}>
            <span><span className="block font-semibold">{u.code}</span>{u.label ? <span className="block text-muted">{u.label}</span> : null}</span>
            <span className="flex flex-wrap gap-1">{u.kind === 'shared' ? <span className="text-muted">Shared area</span> : <StateBadge kind="es_sale" state={u.sale_state} />}<StateBadge kind="es_build" state={u.build_state} /></span>
          </Link></li>)}</ul></div>))}</div>
  );
}
