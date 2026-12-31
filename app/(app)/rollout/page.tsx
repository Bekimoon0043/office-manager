import type { Metadata } from 'next';
import { fmtDateTime } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { SOURCE_KIND, type Control, type RolloutHome } from '@/lib/rollout';
import { count, releaseFields } from '@/components/rollout/parts';
import { Action } from '@/components/action';
import { Badge, Empty, NextStep, PageHeader, Row, RowLink, Section, StateBadge } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Rollout' };

export default async function RolloutPage() {
  const [h, controls] = await Promise.all([read<RolloutHome>('rollout_home'), read<Control[]>('record_controls')]);
  const open = h.releases.filter((r) => r.state !== 'closed'), closed = h.releases.filter((r) => r.state === 'closed'), first = open.find((r) => r.state === 'stopped') ?? open[0];
  const row = (r: (typeof open)[number]) => <RowLink key={r.id} href={`/rollout/${r.id}`} emphasis={r.state === 'stopped'} refText={r.ref} title={r.title} meta={<><span className="num">{r.build}</span><span>Coordinator {r.coordinator}</span>{r.open_points ? <span className="num font-semibold text-danger">{count(r.open_points, 'open point')}</span> : null}</>} right={<><StateBadge kind="ro_release" state={r.state} /><span className="num text-muted">{r.live_at ? `In use since ${fmtDateTime(r.live_at)}` : r.starts_at ? `Start ${fmtDateTime(r.starts_at)}` : 'No date yet'}</span></>} />;
  return (
    <>
      <PageHeader title="Rollout" actions={h.can_open ? <Action label="Prepare a release" variant="primary" operation="rollout.save" redirectTo="/rollout/{release_id}" description="A release moves named kinds of work to this platform. All its checks open at once." fields={releaseFields()} /> : null}>Moving the work of the company to this platform, one part at a time.</PageHeader>
      {first ? <NextStep idle={first.state === 'live'} label={first.state === 'stopped' ? 'Stopped' : undefined} text={first.state === 'stopped' ? `${first.title} is stopped. Use the continuity register.` : first.state === 'live' ? `${first.title} is in use.` : first.open_points ? `${first.title} has ${count(first.open_points, 'open point')}.` : `${first.title} has no open point.`} holder={first.coordinator} /> : null}
      <Section title="Releases" count={open.length} className="mb-5">{open.length ? open.map(row) : <Empty>No release is being prepared.</Empty>}</Section>
      <Section title="Which record counts" count={controls.length} className="mb-5">{controls.length ? controls.map((c) => <Row key={c.process} className="flex flex-wrap items-center justify-between gap-3"><span className="min-w-0"><span className="block font-semibold">{c.process}</span><span>{c.source}</span></span><span className="flex flex-wrap items-center gap-3"><Badge tone={c.kind === 'continuity' ? 'danger' : c.kind === 'platform' ? 'ok' : 'neutral'}>{SOURCE_KIND[c.kind]}</Badge><span className="num text-muted">Since {fmtDateTime(c.from_at)}</span></span></Row>) : <Empty>No work was moved by a release yet. The earlier records still count.</Empty>}</Section>
      {closed.length ? <Section title="Closed releases" count={closed.length}>{closed.map(row)}</Section> : null}
    </>
  );
}
