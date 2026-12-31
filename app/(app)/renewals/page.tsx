import type { Metadata } from 'next';
import { projectOptions } from '@/lib/data';
import { read } from '@/lib/core/queries';
import { asOptions, KINDS, type RenewalsOverview } from '@/lib/renewals';
import { Action } from '@/components/action';
import { peopleFields, RenewalRow, sourceFields } from '@/components/renewal';
import { Empty, PageHeader, Section, StatTiles, Tabs } from '@/components/ui/display';
import { Yours } from '@/components/buying/yours';
import { SettledList } from '@/components/motion/settled-list';
import { ChartCard, Columns } from '@/components/graphs/parts';

export const metadata: Metadata = { title: 'Renewals' };

export default async function RenewalsPage({ searchParams }: { searchParams: Promise<{ view?: string }> }) {
  const sp = await searchParams;
  const [o, projects] = await Promise.all([read<RenewalsOverview>('renewals_overview'), projectOptions()]);
  const current = o.items.filter((x) => x.state !== 'ended');
  const ended = o.items.filter((x) => x.state === 'ended');
  const view = sp.view === 'ended' ? 'ended' : 'current';
  const unverified = current.filter((x) => x.state === 'unverified');
  const open = current.filter((x) => x.state === 'active' && x.case);
  const late = current.filter((x) => x.days_left !== null && x.days_left < 0);
  const later = current.filter((x) => x.state === 'active' && !x.case);
  const months = Array.from({ length: 12 }, (_, i) => {
    const d = new Date(Date.UTC(Number(o.today.slice(0, 4)), Number(o.today.slice(5, 7)) - 1 + i, 1)), key = d.toISOString().slice(0, 7);
    const word = (month: 'short' | 'long') => new Intl.DateTimeFormat('en-GB', { month, timeZone: 'UTC' }).format(d);
    return { key, label: word('short'), name: `${word('long')} ${key.slice(0, 4)}`, value: current.filter((x) => x.deadline?.startsWith(key) && (x.days_left ?? 0) >= 0).length, ink: i === 0 ? 'chart-3' as const : 'chart-1' as const };
  });
  return (
    <>
      <div>
        <PageHeader
          title="Renewals"
          actions={o.can_register ? (
            <Action
              label="Register an obligation" variant="primary" operation="renewal.save" redirectTo="/renewals/{renewal_id}"
              description="Enter what the official document says. Leave out what you cannot confirm. Reminders start only after the verifier has checked it."
              fields={[
                { name: 'kind', label: 'Type', type: 'select', required: true, options: asOptions(KINDS) },
                { name: 'title', label: 'What must be kept valid', required: true },
                { name: 'issuing_office', label: 'Issuing office', required: true },
                { name: 'site', label: 'Site or branch' },
                { name: 'project_id', label: 'Project', type: 'select', options: projects, help: 'Only when it belongs to one project.' },
                ...sourceFields(null),
                ...peopleFields(o.eligible),
              ]}
            />
          ) : undefined}
        >
          <p className="mt-2 max-w-2xl text-sm text-muted">Licenses, permits, insurance and other dated obligations. A receipt or a payment never renews one. Only a verified replacement does.</p>
        </PageHeader>
      </div>
      <Tabs current={view} tabs={[{ key: 'current', label: 'Current', href: '/renewals', count: current.length }, { key: 'ended', label: 'Ended', href: '/renewals?view=ended', count: ended.length }]} />
      {view === 'ended' ? (
        <Section>{ended.length ? ended.map((x) => <RenewalRow key={x.id} x={x} />) : <Empty>No obligation has ended.</Empty>}</Section>
      ) : (
        <>
          <Yours types={['renewal']} />
          <StatTiles items={[
            { label: 'Past the deadline', value: late.length, tone: late.length ? 'danger' : 'neutral' },
            { label: 'Renewal in progress', value: open.length, href: '#open' },
            { label: 'Not verified yet', value: unverified.length, tone: unverified.length ? 'warn' : 'neutral', href: '#unverified' },
            { label: 'Coming up', value: later.length, href: '#later' },
          ]} />
          {months.some((m) => m.value) ? <ChartCard title="What falls due in the next 12 months" note="Obligations with a verified date" className="mb-5"><Columns unit={['obligation', 'obligations']} items={months} height={96} /></ChartCard> : null}
          <Section id="open" title="Renewal in progress" count={open.length} className="mb-5">
            {open.length ? <SettledList>{open.map((x) => <RenewalRow key={x.id} x={x} />)}</SettledList> : <Empty>No renewal is being processed.</Empty>}
          </Section>
          <Section id="unverified" title="Not verified yet" count={unverified.length} className="mb-5">
            {unverified.length ? <SettledList>{unverified.map((x) => <RenewalRow key={x.id} x={x} />)}</SettledList> : <Empty>Every obligation you can see has a verified date.</Empty>}
          </Section>
          <Section id="later" title="Coming up" count={later.length}>
            {later.length ? later.map((x) => <RenewalRow key={x.id} x={x} />) : <Empty>No later renewals.</Empty>}
          </Section>
        </>
      )}
    </>
  );
}
