import type { Metadata } from 'next';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDateTime, fmtNumber } from '@/lib/format';
import { read } from '@/lib/core/queries';
import type { EventsHome } from '@/lib/growth/types';
import { EventButton } from '@/components/growth/events';
import { Buttons, Do, many } from '@/components/growth/shared';
import { person } from '@/components/contracts/shared';
import { LINK, note, text } from '@/components/engineering/shared';
import { List } from '@/components/stock/shared';
import { NextStep, PageHeader, Row, RowLink, Section, StateBadge, StatTiles, Tabs } from '@/components/ui/display';
import { Bars, ChartCard } from '@/components/graphs/parts';

export const metadata: Metadata = { title: 'Events' };

export default async function EventsPage({ searchParams }: { searchParams: Promise<{ view?: string }> }) {
  const [sp, d] = await Promise.all([searchParams, read<EventsHome | null>('events_home')]);
  if (!d) notFound();
  const view = sp.view === 'organizers' ? 'organizers' : 'events', live = d.events.filter((e) => ['draft', 'review', 'published'].includes(e.state)), trouble = live.find((e) => e.runs && e.totals.exceptions > 0), verify = d.organizers.find((o) => o.can_verify), mine = d.organizers.filter((o) => o.runs && o.state === 'active'), next = live.filter((e) => e.state === 'published' && e.starts_at).sort((a, b) => String(a.starts_at).localeCompare(String(b.starts_at)))[0];
  const sum = (k: 'confirmed' | 'capacity' | 'exceptions') => live.reduce((n, e) => n + Number(e.totals[k]), 0);
  return (
    <>
      <PageHeader title="Events" kicker="Growth" actions={view === 'organizers' ? (d.can.organizer ? <Do op="booking.organizer" variant="primary" label="Add an organizer" title="Add an organizer" description="Another person checks the organizer. Only its operators see who takes part." fields={[text('name', 'Name', '', { required: true }), text('contact', 'Contact', '', { required: true }), person('support_id', 'Who decides on exceptions'), many('operators', 'Operators', d.people, { required: true })]} /> : null) : mine.length ? <EventButton organizers={mine.map((o) => ({ value: o.id, label: o.name }))} /> : null} />
      {trouble ? <NextStep text={`${trouble.title} has an open exception.`}><Link className={LINK} href={`/events/${trouble.id}?view=exceptions`}>Open the event</Link></NextStep>
        : verify ? <NextStep mine text={`Check the organizer ${verify.name}.`}><Link className={LINK} href="/events?view=organizers">Open the organizers</Link></NextStep>
        : next ? <NextStep idle text={`Next: ${next.title}, ${fmtDateTime(next.starts_at)}.`}><Link className={LINK} href={`/events/${next.id}`}>Open the event</Link></NextStep> : <NextStep idle text="No event is planned." />}
      <StatTiles items={[{ label: 'Coming events', value: live.length }, { label: 'Places taken', value: `${fmtNumber(sum('confirmed')) || 0} of ${fmtNumber(sum('capacity')) || 0}` }, { label: 'Open exceptions', value: sum('exceptions'), tone: sum('exceptions') ? 'danger' : undefined }]} />
      <Tabs current={view} tabs={[{ key: 'events', label: 'Events', href: '/events' }, { key: 'organizers', label: 'Organizers', href: '/events?view=organizers', count: d.organizers.filter((o) => o.can_verify).length || undefined }]} />
      {view === 'organizers' ? <Section title="Organizers" count={d.organizers.length}><List rows={d.organizers} empty="No organizer is registered.">{(o) => <div key={o.id} id={o.id}><Row emphasis={o.can_verify}><div className="flex flex-wrap justify-between gap-2"><p className="font-semibold">{o.name} <span className="num font-normal text-muted">{o.ref}</span></p><StateBadge kind="ev_event" state={o.state} /></div><p className="text-muted">{o.contact}. Exceptions: {o.support_name}. Operators: {o.operator_names.join(', ')}</p>{o.verified_by_name ? <p className="text-muted">Checked by {o.verified_by_name}</p> : null}{o.can_verify ? <Buttons><Do op="booking.organizer" size="sm" variant="primary" base={{ organizer_id: o.id, step: 'verify' }} label="Confirm the check" title={`Check ${o.name}`} fields={[note('What you compared')]} /></Buttons> : null}</Row></div>}</List></Section>
        : <>{live.filter((e) => Number(e.totals.capacity) > 0).length > 1 ? <ChartCard title="How full each event is" note="A full line means no place is left." className="mb-5"><Bars unit={['percent', 'percent']} most={100} items={live.filter((e) => Number(e.totals.capacity) > 0).map((e) => ({ label: e.title, value: Math.round((Number(e.totals.confirmed) / Number(e.totals.capacity)) * 100), text: <><span className="font-semibold">{e.totals.confirmed}</span> of {e.totals.capacity}</>, href: `/events/${e.id}` }))} /></ChartCard> : null}<Section title="Events" count={live.length}><List rows={d.events} keep={20} first={(e) => ['draft', 'review', 'published'].includes(e.state)} empty="No event is planned. An organizer must be checked first.">{(e) => <RowLink key={e.id} href={`/events/${e.id}`} refText={e.ref} title={e.title} emphasis={e.totals.exceptions > 0} meta={<><span>{e.organizer}, {e.place}</span>{e.starts_at ? <span className="num">{fmtDateTime(e.starts_at)}</span> : null}{e.totals.exceptions ? <span className="font-semibold text-danger">{e.totals.exceptions} open {e.totals.exceptions === 1 ? 'exception' : 'exceptions'}</span> : null}</>} right={<><span className="num text-muted">{e.totals.confirmed} of {e.totals.capacity}</span><StateBadge kind="ev_event" state={e.state} /></>} />}</List></Section></>}
    </>
  );
}
