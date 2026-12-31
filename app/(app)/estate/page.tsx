import type { Metadata } from 'next';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDate, fmtDateTime, fmtMoney } from '@/lib/format';
import { read } from '@/lib/core/queries';
import type { EstateHome } from '@/lib/growth/types';
import { Building, UnitForm, unitName } from '@/components/growth/estate';
import { LINK } from '@/components/engineering/shared';
import { Empty, NextStep, PageHeader, RowLink, Section, StateBadge, StatTiles } from '@/components/ui/display';
import { Donut } from '@/components/graphs/donut';
import { ChartCard } from '@/components/graphs/parts';

export const metadata: Metadata = { title: 'Building units' };

export default async function EstatePage() {
  const d = await read<EstateHome | null>('estate_home');
  if (!d) notFound();
  const sale = d.units.filter((u) => u.kind === 'unit'), n = (s: string) => sale.filter((u) => u.sale_state === s).length, ending = sale.filter((u) => u.sale_state === 'held' && u.until).sort((a, b) => String(a.until).localeCompare(String(b.until)))[0], groups = [...new Set(d.units.map((u) => `${u.project}|${u.building}`))].sort();
  return (
    <>
      <PageHeader title="Building units" kicker="Growth" actions={d.can ? <UnitForm projects={d.projects} documents={d.documents} /> : null} />
      {d.late.length ? <NextStep text={`${d.late[0].title} for ${d.late[0].unit} needs attention.`}><Link className={LINK} href={`/estate/${d.late[0].unit_id}`}>Open the unit</Link></NextStep>
        : ending ? <NextStep text={`${unitName(ending)} is held until ${fmtDateTime(ending.until)}.`}><Link className={LINK} href={`/estate/${ending.id}`}>Open the unit</Link></NextStep> : <NextStep idle text={d.units.length ? 'No hold or payment needs attention.' : 'No unit is recorded.'} />}
      <StatTiles items={[{ label: 'Available', value: n('available'), tone: n('available') ? 'ok' : undefined }, { label: 'Held', value: n('held'), tone: n('held') ? 'warn' : undefined }, { label: 'Allocated', value: n('allocated') }, { label: 'Not for sale', value: n('unavailable') }]} />
      {sale.length > 1 ? <ChartCard title="Units for sale or lease" className="mb-5 max-w-xl"><Donut unit={['unit', 'units']} parts={[{ label: 'Available', value: n('available'), ink: 'ok' }, { label: 'Held', value: n('held'), ink: 'warn' }, { label: 'Allocated', value: n('allocated'), ink: 'chart-2' }, { label: 'Not for sale', value: n('unavailable'), ink: 'chart-rest' }]} /></ChartCard> : null}
      {d.late.length ? <Section title="Payments that need attention" count={d.late.length} className="mb-5">{d.late.map((p, i) => <RowLink key={i} href={`/estate/${p.unit_id}`} title={`${p.unit}: ${p.title}`} emphasis meta={<span className="num">{fmtMoney(p.amount, p.currency)}, due {fmtDate(p.due_on)}</span>} right={<StateBadge kind="es_payment" state={p.state} />} />)}</Section> : null}
      {groups.length ? groups.map((g) => { const [project, building] = g.split('|'), units = d.units.filter((u) => u.project === project && u.building === building); return <Section key={g} title={`${building}, ${project}`} count={units.length} className="mb-5"><Building units={units} /></Section>; }) : <Section title="Units"><Empty>No unit is recorded. A unit belongs to a project and needs its approved drawing.</Empty></Section>}
    </>
  );
}
