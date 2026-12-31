import type { Metadata } from 'next';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDate } from '@/lib/format';
import { read } from '@/lib/core/queries';
import type { SpacesHome } from '@/lib/growth/types';
import { Do } from '@/components/growth/shared';
import { LINK, pick, text } from '@/components/engineering/shared';
import { List } from '@/components/stock/shared';
import { NextStep, PageHeader, RowLink, Section, StateBadge, StatTiles } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Smart Spaces' };

export default async function SpacesPage() {
  const d = await read<SpacesHome | null>('spaces_home');
  if (!d) notFound();
  const open = d.zones.filter((z) => !z.credited_at), next = [...open].sort((a, b) => Number(b.open) - Number(a.open))[0];
  return (
    <>
      <PageHeader title="Smart Spaces" kicker="Growth" actions={d.can ? <Do op="space.zone" variant="primary" label="Add a zone" title="Add a zone" redirectTo="/spaces/{zone_id}" description="Several work packages meet in a zone. Its acceptance counts once, on one milestone package." fields={[pick('project_id', 'Project', d.projects, { required: true }), text('name', 'Name of the zone', '', { required: true }), pick('package_id', 'Milestone package for the shared handover', d.packages, { required: true, help: 'A package of the same project that is measured by milestone.' })]} /> : null}><p className="max-w-3xl text-sm text-muted">Rooms where construction, equipment and software must work together.</p></PageHeader>
      {next ? <NextStep text={Number(next.open) ? `${next.name} has ${next.open} open ${Number(next.open) === 1 ? 'point' : 'points'}.` : `${next.name} is ready for the shared acceptance.`}><Link className={LINK} href={`/spaces/${next.id}`}>Open the zone</Link></NextStep> : <NextStep idle text={d.zones.length ? 'Every zone is accepted.' : 'No zone is recorded.'} />}
      <StatTiles items={[{ label: 'Open zones', value: open.length }, { label: 'Open points', value: open.reduce((n, z) => n + Number(z.open), 0), tone: open.some((z) => Number(z.open)) ? 'warn' : undefined }, { label: 'Accepted', value: d.zones.length - open.length }]} />
      <Section title="Zones" count={d.zones.length}><List rows={d.zones} empty="No zone is recorded. A zone needs a project with a milestone package.">{(z) => <RowLink key={z.id} href={`/spaces/${z.id}`} refText={z.ref} title={z.name} meta={<><span>{z.project}</span><span className="num">{z.places} {Number(z.places) === 1 ? 'installation' : 'installations'}</span>{Number(z.open) ? <span className="font-semibold text-warn">{z.open} open</span> : null}</>} right={<><StateBadge kind="sp_zone" state={z.credited_at ? 'accepted' : 'open'} />{z.credited_at ? <span className="num text-muted">{fmtDate(z.credited_at)}</span> : null}</>} />}</List></Section>
    </>
  );
}
