import type { Option } from '@/components/action';
import { toLocalInput } from '@/lib/format';
import type { EventPage } from '@/lib/growth/types';
import { Do, rows } from '@/components/growth/shared';
import { check, moment } from '@/components/contracts/shared';
import { note, pick, text } from '@/components/engineering/shared';
import { number } from '@/components/stock/shared';

const ZONES = ['Africa/Addis_Ababa', 'Africa/Nairobi', 'Africa/Cairo', 'Africa/Johannesburg', 'Asia/Dubai', 'Asia/Riyadh', 'Europe/Istanbul', 'Europe/London', 'Europe/Berlin', 'America/New_York', 'UTC'];
/** The time as people at the place read it. */
export const at = (v: string | null | undefined, zone: string) => (v ? new Intl.DateTimeFormat('en-GB', { day: 'numeric', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit', hourCycle: 'h23', timeZone: zone }).format(new Date(v)) : '');

export function EventButton({ organizers, e }: { organizers?: Option[]; e?: EventPage }) {
  const zones = e && !ZONES.includes(e.time_zone) ? [e.time_zone, ...ZONES] : ZONES, out = e?.state === 'published';
  return <Do op="booking.event" kit="event" base={e ? { event_id: e.id } : undefined} label={e ? 'Change' : 'Plan an event'} title={e ? 'Change the event' : 'Plan an event'} variant={e ? undefined : 'primary'} redirectTo={e ? undefined : '/events/{event_id}'} description={out ? 'The change is published as a new version. More places need a decision on an exception.' : 'Enter every time in company time. Nobody can book until the event is published.'} fields={[
    ...(e ? [] : [pick('organizer_id', 'Organizer', organizers ?? [], { required: true, defaultValue: organizers?.length === 1 ? organizers[0].value : '' })]), text('title', 'Title', e?.title, { required: true }), text('place', 'Place', e?.place, { required: true }), pick('time_zone', 'Time zone of the place', zones.map((z) => ({ value: z, label: z.replace('_', ' ') })), { required: true, defaultValue: e?.time_zone ?? 'Africa/Addis_Ababa' }),
    moment('opens_at', 'Registration opens', { defaultValue: toLocalInput(e?.opens_at) }), moment('closes_at', 'Registration closes', { defaultValue: toLocalInput(e?.closes_at) }),
    rows('sessions', 'Sessions', [{ name: 'name', label: 'Name' }, { name: 'starts_at', label: 'Starts', type: 'datetime' }, { name: 'ends_at', label: 'Ends', type: 'datetime' }, { name: 'capacity', label: 'Places', type: 'number' }], { required: true, defaultRows: e?.sessions.filter((s) => !s.cancelled_at).map((s) => ({ name: s.name, starts_at: toLocalInput(s.starts_at), ends_at: toLocalInput(s.ends_at), capacity: String(s.capacity) })) ?? [{}] }),
    { ...note('Who can take part', true, 'criteria'), defaultValue: e?.criteria ?? '' }, { ...note('Rules for cancelling', true, 'cancellation'), defaultValue: e?.cancellation ?? '' }, pick('reentry', 'Coming back after leaving', [{ value: 'not_allowed', label: 'Not allowed' }, { value: 'allowed', label: 'Allowed' }], { required: true, defaultValue: e?.reentry ?? 'not_allowed' }),
    number('hold_minutes', 'Minutes a place is held', e?.hold_minutes ?? 15), check('paid', 'People pay for it', { defaultValue: e?.paid ?? false }), { ...number('price', 'Price of one place', e?.price), showIf: { field: 'paid', equals: true } }, { ...text('currency', 'Currency', e?.currency ?? 'ETB', { required: true }), showIf: { field: 'paid', equals: true } },
    ...(out ? [note('Why it changes', true, 'reason')] : []),
  ]} />;
}
