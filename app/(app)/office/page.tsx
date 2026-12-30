import type { Metadata } from 'next';
import Link from 'next/link';
import { choose } from '@/lib/stock';
import { getMe, read } from '@/lib/session';
import { KINDS, type Brief, type Home, type Kind, type PersonRow } from '@/lib/office';
import { Action } from '@/components/action';
import { ITEM, check, person } from '@/components/contracts/shared';
import { note, pick, text } from '@/components/engineering/shared';
import { day } from '@/components/stock/shared';
import { Button } from '@/components/ui/button';
import { departureFields, errandFields, hiringFields, leaveFields, letterFields, meetingFields, moveFields, noticeFields, receiveFields, startFields, supplyFields, supportFields, travelFields } from '@/components/office/fields';
import { Balances, CaseRow, NextRow, span } from '@/components/office/shared';
import { Badge, Empty, FilterChips, PageHeader, RowLink, Section, Split, Tabs } from '@/components/ui/display';
import { Yours } from '@/components/buying/yours';
import { SettledList } from '@/components/motion/settled-list';
import { Bars, ChartCard } from '@/components/graphs/parts';
import { tally } from '@/components/graphs/split';

export const metadata: Metadata = { title: 'People and office' };

const VIEWS = [['now', 'Now'], ['leave', 'Leave'], ['services', 'Requests and trips'], ['letters', 'Letters and notices'], ['meetings', 'Meetings'], ['people', 'People']] as const;
const LISTS: Record<string, Kind[]> = { leave: ['leave'], services: ['supplies', 'support', 'errand', 'travel', 'duty'], letters: ['letter_in', 'letter_out', 'notice'], meetings: ['meeting'], people: ['hiring', 'onboarding', 'probation', 'transfer', 'departure', 'correction'] };

export default async function OfficePage({ searchParams }: { searchParams: Promise<{ view?: string; kind?: string; closed?: string }> }) {
  const sp = await searchParams;
  const view = VIEWS.find(([k]) => k === sp.view)?.[0] ?? 'now', closed = sp.closed === '1';
  const [me, h] = await Promise.all([getMe(), read<Home>('office_home')]);
  const kinds = LISTS[view] ?? [], kind = kinds.find((k) => k === sp.kind) ?? null;
  const rows = view === 'now' ? [] : await read<Brief[]>('office_list', { p_kinds: kind ? [kind] : kinds, p_closed: closed });
  const staff = view === 'people' ? await read<PersonRow[]>('office_people') : [];
  const teams = tally(staff.filter((p) => p.status !== 'departed').map((p) => p.division ?? 'No division yet'), 8);
  const url = (o: { kind?: string | null; closed?: boolean }) => `/office?${new URLSearchParams({ view, ...(o.kind ? { kind: o.kind } : {}), ...(o.closed ? { closed: '1' } : {}) })}`;
  return (
    <>
      <div><PageHeader title="People and office" actions={<>
        <Button asChild variant="secondary"><Link href="/office/calendar">Calendar</Link></Button>
        <Button asChild variant="secondary"><Link href="/office/people/me">My staff file</Link></Button>
        {h.can.mgt || h.can.process ? <Button asChild variant="secondary"><Link href="/office/setup">Setup</Link></Button> : null}
      </>} /></div>
      <Tabs current={view} tabs={VIEWS.map(([key, label]) => ({ key, label, href: key === 'now' ? '/office' : `/office?view=${key}` }))} />
      {view === 'now' ? <Yours types={['office_', 'staff_', 'leave_']} rest={false} /> : null}
      <div className="mb-5 flex flex-wrap gap-2 empty:hidden">{await actions(view, h, me.person.id)}</div>
      {view === 'now' ? <Split side={
          <Section title="Away in the next two weeks" count={h.away.length} className="mb-5">{h.away.length ? h.away.map((a, i) => <p key={i} className={ITEM}><span className="font-semibold">{a.name}</span> <span className="num">{span(a.starts_on, a.ends_on, a.part)}</span>{a.cover ? <span className="text-muted"> · {a.cover} stands in</span> : null}</p>) : <Empty>Everybody is here.</Empty>}</Section>
        }>
          <Section title="Waits for you" count={h.next.length} className="mb-5">{h.next.length ? <SettledList>{h.next.map((n, i) => <NextRow key={`${n.id}-${n.action}-${h.next.slice(0, i).filter((x) => x.id === n.id && x.action === n.action).length}`} n={n} />)}</SettledList> : <Empty>No office matter waits for you.</Empty>}</Section>
          {h.open_cover.length ? <Section title="Duties without cover" count={h.open_cover.length} className="mb-5">{h.open_cover.map((x) => <CaseRow key={x.id} x={x} extra={<span className="font-semibold text-danger">{x.uncovered} not covered</span>} />)}</Section> : null}
          <Section title="Your open requests" count={h.mine.length} className="mb-5">{h.mine.length ? h.mine.map((x) => <CaseRow key={x.id} x={x} />) : <Empty>You have no open request.</Empty>}</Section>
        </Split> : <>
        {view === 'leave' ? <Section title="Your leave" className="mb-5"><Balances rows={h.balances} /></Section> : null}
        {view === 'people' && teams.length > 1 ? <ChartCard title="People by division" className="mb-5"><Bars unit={['person', 'people']} items={teams} /></ChartCard> : null}
        {view === 'people' && staff.length ? <Section title="Staff" count={staff.length} className="mb-5">{staff.map((p) => (
          <RowLink key={p.id} href={`/office/people/${p.id}`} emphasis={Boolean(p.to_check)} refText={p.ref} title={p.name} meta={<>{p.job_title ? <span>{p.job_title}</span> : null}{p.division ? <span>{p.division}</span> : null}{p.supervisor ? <span>Reports to {p.supervisor}</span> : null}</>}
            right={<>{p.status !== 'active' ? <Badge tone={p.status === 'departed' ? 'neutral' : 'warn'}>{{ pending: 'Not started', suspended: 'Suspended', departed: 'Left' }[p.status] ?? p.status}</Badge> : p.away ? <Badge>Away</Badge> : null}{p.to_check ? <Badge tone="warn">{p.to_check} to check</Badge> : null}{p.missing ? <span className="text-muted">{p.missing} missing {p.missing === 1 ? 'paper' : 'papers'}</span> : null}</>} />))}</Section> : null}
        {kinds.length > 1 ? <FilterChips label="Kind" current={kind} options={[{ key: null, label: 'All', href: url({ closed }) }, ...kinds.map((k) => ({ key: k, label: KINDS[k], href: url({ kind: k, closed }) }))]} /> : null}
        <Section title={closed ? 'Closed' : 'Open'} count={rows.length} action={<Link className="tap inline-flex min-h-11 items-center text-sm font-semibold text-brand hover:underline" href={url({ kind, closed: !closed })}>{closed ? 'Show open' : 'Show closed'}</Link>}>{rows.length ? rows.map((x) => <CaseRow key={x.id} x={x} />) : <Empty>{closed ? 'Nothing is closed yet.' : 'Nothing is open here.'}</Empty>}</Section>
      </>}
    </>
  );
}

async function actions(view: (typeof VIEWS)[number][0], h: Home, me: string) {
  const to = '/office/cases/{case_id}', can = h.can;
  const leave = <Action key="leave" label="Ask for leave" variant={view === 'leave' ? 'primary' : 'secondary'} operation="leave.request" redirectTo={to} fields={leaveFields(h.types)} disabledReason={h.types.length ? null : 'Management has not confirmed a leave rule yet.'} />;
  const urgent = <Action key="urgent" label="Report an urgent absence" operation="leave.urgent" redirectTo={to} description="For today or tomorrow. The dates and the kind of leave are completed later." fields={[...(can.mgt || can.team || can.lead ? [person('person_id', 'Who is away', me)] : []), day('starts_on', 'From', '', { help: 'Empty means today.' }), day('ends_on', 'Last day, if known'), note('Reason', false, 'reason', 'Only the supervisor and management can read this.')]} />;
  const supplies = <Action key="supplies" label="Ask for supplies" operation="supplies.ask" redirectTo={to} fields={await supplyFields()} />;
  const support = <Action key="support" label="Ask IT for help" operation="support.ask" redirectTo={to} fields={supportFields} />;
  const visit = <Action key="visit" label="Send somebody to an office" operation="errand.ask" redirectTo={to} description="The processor plans the visit and brings back the result." fields={await errandFields()} />;
  const trip = <Action key="trip" label="Plan a trip" operation="travel.request" redirectTo={to} description="Your supervisor decides about the purpose, Finance about the cost." fields={await travelFields()} />;
  if (view === 'now') return <>{leave}{urgent}{supplies}{support}{visit}{trip}</>;
  if (view === 'leave') return <>{leave}{urgent}</>;
  if (view === 'services') return <>{supplies}{support}{visit}{trip}</>;
  if (view === 'meetings') return <Action label="Call a meeting" variant="primary" operation="meeting.save" redirectTo={to} fields={await meetingFields()} />;
  if (view === 'letters') {
    const old = can.doc || can.mgt || can.lead ? await read<Brief[]>('office_list', { p_kinds: ['notice'] }) : [];
    return <>
      {can.doc || can.mgt || can.proc ? <Action label="Register a letter" variant="primary" operation="letter.receive" redirectTo={to} fields={await receiveFields()} /> : null}
      <Action label="Write a letter" operation="letter.draft" redirectTo={to} description="Attach the draft. It goes out after its release." fields={await letterFields()} />
      {can.doc || can.mgt || can.lead ? <Action label="Issue a notice" operation="memo.save" redirectTo={to} fields={await noticeFields(me, undefined, old.filter((x) => x.state === 'open').map((x) => ({ value: x.id, label: `${x.ref} ${x.title}` })))} /> : null}
    </>;
  }
  return <>
    {can.mgt || can.lead ? <Action label="Ask for a new position" operation="hiring.request" redirectTo={to} fields={hiringFields()} /> : null}
    {can.mgt ? <Action label="Prepare a new employee" operation="onboarding.open" redirectTo={to} description="For a registered person who has not started, or somebody who comes back." fields={[pick('person_id', 'Person', (await read<PersonRow[]>('office_people')).filter((p) => p.id !== me).map((p) => ({ value: p.id, label: `${p.name} (${p.ref ?? 'no number'})` })), { required: true }), check('returning', 'This person left and comes back'), ...startFields()]} /> : null}
    {can.mgt || can.lead || can.team ? <Action label="Move an employee" operation="move.request" redirectTo={to} description="Both leads and management confirm. Rights in the old division end on the day of the move." fields={[person('person_id', 'Employee', '', { excludePersonIds: [me] }), ...moveFields()]} /> : null}
    {can.mgt || can.lead || can.team ? <Action label="Start a departure" operation="departure.open" redirectTo={to} description="Management confirms it. The access ends at the time you enter, and the clearance runs beside it." fields={[person('person_id', 'Employee', '', { excludePersonIds: [me] }), ...departureFields]} /> : null}
    <Action label="Correct my record" operation="staff.correct" redirectTo={to} fields={[pick('field', 'What is wrong', choose({ full_name: 'Name', phone: 'Phone number', job_title: 'Job title', location: 'Place of work', other: 'Something else' }), { required: true }), text('value', 'It should be', '', { required: true }), note('Why', true, 'reason')]} />
  </>;
}
