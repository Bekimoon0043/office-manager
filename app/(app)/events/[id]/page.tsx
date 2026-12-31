import type { Metadata } from 'next';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDateTime, fmtMoney, fmtNumber } from '@/lib/format';
import { read } from '@/lib/core/queries';
import type { Booking, EventPage } from '@/lib/growth/types';
import { CheckIn } from '@/components/growth/check-in';
import { EventButton, at } from '@/components/growth/events';
import { Buttons, Decision, Do, isOpen, waitsFor } from '@/components/growth/shared';
import { History } from '@/components/decision';
import { LINK, note, pick, text } from '@/components/engineering/shared';
import { List, isId, number } from '@/components/stock/shared';
import { Meters } from '@/components/buying/meters';
import { Empty, Facts, NextStep, PageHeader, Row, Section, Split, StateBadge, StatTiles, Tabs } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Event' };

export default async function EventDetail({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ view?: string }> }) {
  const [{ id }, sp] = await Promise.all([params, searchParams]);
  const e = isId(id) ? await read<EventPage | null>('get_event', { p_id: id }) : null;
  if (!e) notFound();
  const { can, totals: t } = e, base = { event_id: e.id }, zone = e.time_zone, open = e.sessions.filter((s) => !s.cancelled_at), book = open.map((s) => ({ value: s.id, label: `${s.name}, ${s.left} left` })), mine = e.exceptions.find((x) => x.mine && x.state === 'open'), over = open.every((s) => new Date(s.ends_at).getTime() < Date.now());
  const views = [['overview', 'Overview', 0], ...(e.bookings ? [['bookings', 'Bookings', 0]] : []), ...(can.enter ? [['door', 'Check in', 0]] : []), ['exceptions', 'Exceptions', t.exceptions]] as Array<[string, string, number]>, view = views.find(([k]) => k === sp.view)?.[0] ?? 'overview', href = (v: string) => `/events/${e.id}?view=${v}`;
  const reserve = can.book ? <Do op="booking.hold" size="sm" variant="primary" base={{ request_key: crypto.randomUUID() }} label="Hold places" title="Hold places" description={`The places are kept for ${e.hold_minutes} minutes. Confirm the booking before they run out.`} fields={[pick('session_id', 'Session', book, { required: true, defaultValue: book.length === 1 ? book[0].value : '' }), text('participant', 'Name', '', { required: true }), text('contact', 'Contact'), number('places', 'Places', 1)]} /> : null;
  const ask = e.runs && e.state === 'published' ? <Do op="booking.exception" kit="exception" size="sm" label="Ask for more places" title="Ask for more places" description={`${e.support} decides. Nobody is admitted above the capacity.`} fields={[pick('session_id', 'Session', book, { required: true }), number('requested', 'Places asked for'), note('Proposal', true, 'proposal')]} /> : null;
  return (
    <>
      <PageHeader back={{ href: '/events', label: 'Events' }} kicker={<><span className="num">{e.ref}</span> · Event</>} title={e.title} state={<StateBadge kind="ev_event" state={e.state} />} actions={<>
        {can.edit ? <EventButton e={e} /> : null}
        {can.cancel ? <Do op="booking.cancel" base={base} variant="danger" label="Cancel the event" title="Cancel the event" description="Everybody with a booking must be told outside the system." fields={[note('Why', true, 'reason')]} /> : null}
        {can.finish ? <Do op="booking.finish" base={base} label="Close with a report" title="Close with a report" description="The totals are fixed in the report." disabledReason={t.exceptions ? 'An exception is still open.' : t.held ? 'Places are still held.' : e.state === 'published' && !over ? 'A session is not over yet.' : null} fields={[note('Result and what to change next time')]} /> : null}</>} />
      {isOpen(e.approval) ? <NextStep text="Waiting for a decision before it is published." holder={waitsFor(e.approval)} />
        : e.state === 'draft' ? <NextStep mine={can.publish} text={can.publish ? 'Check the details and publish the event.' : 'The organizer is preparing it.'}>{can.publish ? <Do op="booking.publish" base={base} variant="primary" label="Publish" confirm={e.paid ? 'Send this paid event for a decision?' : 'Publish this event? Registration opens at the time shown.'} /> : null}</NextStep>
        : mine ? <NextStep mine text={mine.kind === 'capacity' ? `Decide on more places for ${mine.session}.` : 'Decide on a booking that was paid too late.'}><Link className={LINK} href={href('exceptions')}>Open the exceptions</Link></NextStep>
        : t.exceptions ? <NextStep text="An exception waits for a decision." holder={e.support} />
        : e.state === 'published' ? <NextStep mine={(can.book || can.finish) && over} text={over ? 'Every session is over. Close the event with a report.' : can.book ? `${fmtNumber(open.reduce((n, s) => n + s.left, 0)) || 0} places are left. Registration closes ${at(e.closes_at, zone)}.` : new Date(e.opens_at).getTime() > Date.now() ? `Registration opens ${at(e.opens_at, zone)}.` : 'Registration is closed. Check people in at the door.'}>{over ? null : reserve}</NextStep>
        : <NextStep idle text={e.state === 'cancelled' ? 'This event was cancelled.' : 'This event is closed.'} />}
      <Decision approval={e.approval} />
      <Tabs current={view} tabs={views.map(([key, label, count]) => ({ key, label, href: href(key), count: count || undefined }))} />
      {view === 'door' ? <><Section title="Check in" className="mb-5"><CheckIn eventId={e.id} sessions={open.map((s) => ({ value: s.id, label: s.name }))} /></Section><StatTiles items={[{ label: 'People inside', value: `${t.entered} of ${t.confirmed}` }, { label: 'Refused at the door', value: t.refused }]} /></>
        : view === 'bookings' ? <Section title="Bookings" count={e.bookings?.length} action={reserve}><List rows={e.bookings ?? []} keep={40} empty="Nobody has booked yet.">{(b) => <BookingRow key={b.id} b={b} e={e} />}</List></Section>
        : view === 'exceptions' ? <Section title="Exceptions" count={e.exceptions.length} action={ask}><List rows={e.exceptions} empty="No exception was raised.">{(x) => <div key={x.id} id={x.id}><Row emphasis={x.mine && x.state === 'open'}>
          <div className="flex flex-wrap justify-between gap-2"><p className="font-semibold">{x.kind === 'capacity' ? `More places for ${x.session}` : `Paid after the hold ran out, ${x.session}`}</p><StateBadge kind="ev_booking" state={x.state} /></div><p>{x.proposal}</p><p className="num text-muted">{x.capacity} places, {x.confirmed} confirmed, {x.holds} held, {x.requested} asked for. Decided by {x.decided_by_name ?? x.owner_name}</p>{x.resolution ? <p>{x.resolution}</p> : null}
          {x.mine && x.state === 'open' ? <Buttons><Do op="booking.settle" size="sm" variant="primary" base={{ exception_id: x.id }} label="Decide" title="Decide on the exception" fields={[pick('outcome', 'Decision', [{ value: 'accept', label: 'Accept' }, { value: 'decline', label: 'Decline' }], { required: true }), ...(x.kind === 'capacity' ? [{ ...number('capacity', 'Places the room safely allows', x.capacity + x.requested), showIf: { field: 'outcome', equals: 'accept' } }] : []), note('Reason', true, 'resolution')]} /></Buttons> : null}</Row></div>}</List></Section>
        : <Split sideLabel="This event" side={<>
          <Section title="Details"><Facts items={[['Organizer', e.organizer], ['Exceptions', e.support], ['Place', e.place], ['Time zone', zone.replace('_', ' ')], ['Registration', <span key="r" className="num">{at(e.opens_at, zone)} to {at(e.closes_at, zone)}</span>], ['Who can take part', e.criteria], ['Cancelling', e.cancellation], ['Coming back', e.reentry === 'allowed' ? 'Allowed' : 'Not allowed'], ['Price', e.paid ? fmtMoney(e.price, e.currency) : 'Free'], ['Places are held for', `${e.hold_minutes} minutes`]]} /></Section>
          {e.revisions.length ? <Section title="Published versions" count={e.revisions.length}>{e.revisions.map((r) => <Row key={r.id}><p className="font-semibold">Version {r.no}</p>{r.reason ? <p>{r.reason}</p> : null}<p className="num text-muted">{r.published_by_name}, {fmtDateTime(r.published_at)}</p></Row>)}</Section> : null}
          <Section title="History"><History events={e.history} /></Section></>}>
          {e.report ? <Section title="Report"><Row><p className="whitespace-pre-line">{String(e.report.note ?? '')}</p><p className="num mt-1 text-muted">{[['confirmed', 'confirmed'], ['entered', 'entered'], ['cancelled', 'cancelled'], ['expired', 'ran out'], ['refused', 'refused at the door']].map(([k, l]) => `${String(e.report?.[k] ?? 0)} ${l}`).join(', ')}</p></Row></Section> : null}
          <Section title="Sessions" count={open.length}>{e.sessions.length ? e.sessions.map((s) => <Row key={s.id}><div className="flex flex-wrap justify-between gap-2"><p className="font-semibold">{s.name}</p><span className="num text-muted">{at(s.starts_at, zone)} to {at(s.ends_at, zone).split(', ').pop()}</span></div>{s.cancelled_at ? <p className="text-danger">Cancelled</p> : <div className="mt-2"><Meters whole={s.capacity} items={[{ label: 'Places taken', value: s.used, text: `${s.used} of ${s.capacity}` }, { label: 'Entered', value: s.entered, text: String(s.entered) }]} /></div>}</Row>) : <Empty>No session is planned.</Empty>}</Section>
          <StatTiles items={[{ label: 'Confirmed', value: t.confirmed }, { label: 'Held', value: t.held, tone: t.held ? 'warn' : undefined }, { label: 'Cancelled or ran out', value: Number(t.cancelled) + Number(t.expired) }, { label: 'Entered', value: t.entered }]} />
        </Split>}
    </>
  );
}

function BookingRow({ b, e }: { b: Booking; e: EventPage }) {
  const base = { booking_id: b.id }, live = e.state === 'published' && e.runs, inside = b.places_list.filter((p) => p.first_at).length;
  return (
    <Row emphasis={b.state === 'held'}>
      <div className="flex flex-wrap justify-between gap-2"><p className="font-semibold">{b.participant}, {b.places} {b.places === 1 ? 'place' : 'places'}</p><StateBadge kind="ev_booking" state={b.state} /></div>
      <p className="num text-muted">{[b.ref, b.session, b.contact, b.state === 'held' && b.hold_until ? `held until ${fmtDateTime(b.hold_until)}` : null, b.payment_ref ? `paid ${fmtMoney(b.paid_amount, e.currency)}, ${b.payment_ref}` : null].filter(Boolean).join(' · ')}</p>
      {b.places_list.length ? <p className="num">Registrations: {b.places_list.map((p) => `${p.ref}${p.first_at ? ' (entered)' : ''}`).join(', ')}</p> : null}
      <Buttons>
        {live && ['held', 'expired'].includes(b.state) ? <Do op="booking.confirm" size="sm" variant={b.state === 'held' ? 'primary' : undefined} base={base} label={e.paid ? 'Record the payment' : 'Confirm'} title={`Confirm ${b.participant}`} confirm={e.paid ? undefined : 'Confirm this booking?'} fields={e.paid ? [number('paid_amount', `Amount (${e.currency})`, Number(e.price) * b.places), text('payment_ref', 'Reference of the payment', '', { required: true })] : undefined} /> : null}
        {live && ['held', 'confirmed'].includes(b.state) && !inside ? <Do op="booking.cancel" size="sm" variant="quiet" base={base} label="Cancel" title={`Cancel the booking of ${b.participant}`} fields={[note('Why', true, 'reason')]} /> : null}
      </Buttons>
    </Row>
  );
}
