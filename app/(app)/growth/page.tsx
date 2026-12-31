import type { Metadata } from 'next';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { read } from '@/lib/core/queries';
import { fmtDate } from '@/lib/format';
import type { GrowthHome } from '@/lib/growth/types';
import { UNIT_KIND } from '@/lib/growth/words';
import { ModeBadge } from '@/components/growth/shared';
import { UnitButton } from '@/components/growth/unit-form';
import { LINK } from '@/components/engineering/shared';
import { choices } from '@/components/stock/shared';
import { Empty, NextStep, PageHeader, RowLink, Section, StateBadge, StatTiles } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Optional functions' };

const RANK = ['stopped', 'asked', 'over', 'approved', 'on', 'deferred', 'off', 'rejected'];

export default async function GrowthPage() {
  const d = await read<GrowthHome | null>('growth_home');
  if (!d) notFound();
  const places = d.can_unit ? await choices('places') : [];
  const list = [...d.functions].sort((a, b) => RANK.indexOf(a.mode) - RANK.indexOf(b.mode) || a.code.localeCompare(b.code));
  const first = list.find((f) => ['stopped', 'asked', 'over', 'approved'].includes(f.mode)), n = (m: string) => d.functions.filter((f) => f.mode === m).length, used = n('on');
  const say: Record<string, string> = { stopped: 'stopped. Settle the reason before it starts again.', asked: 'a decision is waiting.', over: 'the trial is over. Record the result.', approved: 'approved. It needs its own release before people use it.' };
  return (
    <>
      <PageHeader title="Optional functions" kicker="Growth" actions={d.can_unit ? <UnitButton wide={d.wide} places={places} units={d.units} /> : null}>
        <p className="max-w-3xl text-sm text-muted">Each function is off until management approves a trial with fixed people, places and dates. <Link className={LINK} href="/growth/templates">Forms and templates</Link></p>
      </PageHeader>
      {first ? <NextStep mine={d.manages} text={`${first.title}: ${say[first.mode]}`} holder={d.manages ? null : 'management'}><Link className={LINK} href={`/growth/${first.code}`}>Open it</Link></NextStep>
        : <NextStep idle text={used ? `${used} of ${d.functions.length} functions ${used === 1 ? 'is' : 'are'} in use. Nothing waits.` : 'Nothing is switched on. Open a function to see what it does and ask for a trial.'} />}
      <StatTiles items={[{ label: 'In use', value: used, tone: used ? 'ok' : undefined }, { label: 'Waiting for a decision', value: n('asked'), tone: n('asked') ? 'gold' : undefined }, { label: 'Stopped', value: n('stopped'), tone: n('stopped') ? 'danger' : undefined }, { label: 'Places and units', value: d.units.filter((u) => u.state === 'open').length, note: 'open', href: '#units' }]} />
      <Section title="Functions" count={list.length} className="mb-5">
        {list.map((f) => <RowLink key={f.code} href={`/growth/${f.code}`} refText={f.ref ?? f.code} title={f.title} emphasis={['stopped', 'over'].includes(f.mode)} right={<ModeBadge mode={f.mode} />}
          meta={<><span>{f.purpose}</span>{f.owner ? <span>Owner: {f.owner}</span> : null}{f.ends_on ? <span className="num">Until {fmtDate(f.ends_on)}</span> : null}{f.mode === 'deferred' && f.review_on ? <span className="num">Look again on {fmtDate(f.review_on)}</span> : null}{f.mine && f.mode === 'on' ? <span className="font-semibold text-ink">You take part</span> : null}</>} />)}
      </Section>
      <Section id="units" title="Places and units" count={d.units.length}>
        {d.units.length ? d.units.map((u) => <RowLink key={u.id} href={`/growth/units/${u.id}`} refText={u.ref} title={u.name} emphasis={u.state === 'deciding'} right={<StateBadge kind="ex_unit" state={u.state} />} meta={<><span>{UNIT_KIND[u.kind]}{u.parent ? ` in ${u.parent}` : ''}</span><span>Lead: {u.lead}</span>{u.state === 'setup' && u.open_steps ? <span className="num">{u.open_steps} setup {u.open_steps === 1 ? 'step' : 'steps'} open</span> : null}</>} />)
          : <Empty>No place or unit is registered. The workshop and new business units start here once their function is in use.</Empty>}
      </Section>
    </>
  );
}
