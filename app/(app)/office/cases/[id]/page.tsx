import type { ReactElement, ReactNode } from 'react';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDate, fmtDateTime, fmtMoney, fmtNumber } from '@/lib/format';
import { subjectHref } from '@/lib/labels';
import { KINDS, PARTS, STAGES, SUPPORT_TYPES, type OfficeCase } from '@/lib/office';
import { choose } from '@/lib/stock';
import { METHODS } from '@/lib/buying';
import { getMe } from '@/lib/session';
import { read } from '@/lib/core/queries';
import type { Approval } from '@/lib/types';
import { Action } from '@/components/action';
import { GateList, History } from '@/components/decision';
import { ITEM, check, moment, person } from '@/components/contracts/shared';
import { DocRef, LINK, note, pick, text } from '@/components/engineering/shared';
import { day, isId, number } from '@/components/stock/shared';
import { caseActions } from '@/components/office/case-actions';
import { file, startFields } from '@/components/office/fields';
import { amountOf, CaseRow, Covers, span, Tracks } from '@/components/office/shared';
import { Badge, Empty, Facts, NextStep, Notice, PageHeader, Section, Split, StateBadge } from '@/components/ui/display';
import { StepPanel } from '@/components/buying/steps';

export const metadata = { title: 'Office case' };
type Rows = Array<[string, ReactNode] | null | false>;
const str = (v: unknown) => (v === null || v === undefined || v === '' ? null : String(v));

export default async function OfficeCasePage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const c = isId(id) ? await read<OfficeCase | null>('get_office_case', { p_id: id }) : null;
  if (!c) notFound();
  const [{ main, more }, approvals] = await Promise.all([caseActions(c), Promise.all((c.requests ?? []).slice(0, 5).map((q) => read<Approval | null>('get_approval', { p_id: q.id })))]);
  const asked = approvals.filter((a): a is Approval => Boolean(a)), now = asked.find((a) => a.request.state === 'open'), last = now ?? asked[0];
  const head = <PageHeader back={{ href: '/office', label: 'People and office' }} kicker={<><span className="num">{c.ref}</span> · {KINDS[c.kind]}</>} title={c.title} state={<StateBadge kind="office" state={c.state} />} />;

  if (c.reach === 'cover') return <>{head}
    <NextStep text={c.covers?.some((x) => !x.accepted_at) ? 'Say if you can stand in.' : 'You stand in for these duties.'} mine={c.covers?.some((x) => !x.accepted_at)} />
    <Section title="Duties you were asked to cover" count={c.covers?.length}>{c.covers?.map((x) => <div key={x.id} className={ITEM}><p className="font-semibold">{x.ref ? <span className="num font-normal text-muted">{x.ref} </span> : null}{x.title}</p>{x.note ? <p>{x.note}</p> : null}<CoverAnswer id={x.id!} accepted={x.accepted_at} /></div>)}</Section></>;

  const myCover = (c.covers ?? []).filter((x) => x.plan === 'stand_in' && x.person_id === c.me && !x.accepted_at && !x.declined_note);
  const plans = !c.can.subject && (c.can.supervises || c.can.leads) && c.state === 'open' && Boolean(c.uncovered);
  // checks of a new or leaving employee: management may confirm each of them, but only the ones that wait for the reader are the reader's step
  const checksOpen = c.state === 'open' ? (c.tracks ?? []).filter((t) => t.state === 'open') : [];
  const reader = await getMe();
  const myChecks = checksOpen.filter((t) => t.mine && (!t.waiting_on || t.waiting_on.includes(reader.person.name) || (reader.is_mgt && t.waiting_on === 'Management'))), theirs = checksOpen.filter((t) => !myChecks.includes(t));
  const myTrack = myChecks.length > 0;
  const first = (main as Array<ReactElement<{ label?: string; variant?: string }>>).find((x) => x.props.variant === 'primary');
  const mine = plans || Boolean(first) || myTrack;
  // the reader has the move although the general sentence names a role: the action itself is the command
  const label = first?.props.label;
  const command = label === 'I have read it' ? 'Read this notice and confirm it' : label && /^(The|IT|Management) /.test(c.step ?? '') ? (label.startsWith('It ') ? 'Check the solution, then say if it works' : label) : !first && !myTrack && plans ? 'Arrange cover for open duties' : null;
  const d = c.details ?? {};
  const names = (list: typeof checksOpen) => list.map((t) => t.title.toLowerCase()).join(', ');
  const holders = [...new Set(theirs.map((t) => t.waiting_on ?? 'nobody yet'))].map((who) => `${names(theirs.filter((t) => (t.waiting_on ?? 'nobody yet') === who))} (${who})`).join('; ');
  const checksText = !checksOpen.length || (c.kind === 'departure' && !d.ended_at) ? null : (
    <>{myChecks.length ? `Finish your ${myChecks.length === 1 ? 'check' : 'checks'}: ${names(myChecks)}.` : `${theirs.length} ${theirs.length === 1 ? 'check is' : 'checks are'} open.`}
      {theirs.length ? <span className="mt-1 block text-sm font-normal text-muted">With others: {holders}.</span> : null}</>
  );
  return (
    <>
      {head}
      <StepPanel text={c.closed_at ? c.outcome ?? 'Closed' : command ?? checksText ?? c.step} idle={Boolean(c.closed_at)} reviews={[now]} decide="Check the facts and decide." wait={c.step} holder={c.closed_at || (checksText && theirs.length) ? null : c.owner} mine={mine}
        to={!c.closed_at && !first && (myTrack ? { href: '#checks', label: 'Go to your checks' } : plans && { href: '#cover', label: 'Go to the cover' })}>{main}{more}</StepPanel>
      {d.replaced_by ? <Notice tone="warn" title="A newer version is in force"><Link className={LINK} href={`/office/cases/${String(d.replaced_by)}`}>Open the version in force</Link></Notice> : null}
      <Split side={<>
        <Section title="Details" className="mb-5"><Facts items={facts(c)} /></Section>
        {c.parent || c.children.length ? <Section title="Belongs together" className="mb-5">{c.parent ? <CaseRow x={c.parent} /> : null}{c.children.map((x) => <CaseRow key={x.id} x={x} />)}</Section> : null}
        {c.files?.length ? <Section title="Files" count={c.files.length} className="mb-5">{c.files.map((f, i) => <div key={i} className={ITEM}><p className="text-muted">{f.purpose}, {f.by}, <span className="num">{fmtDate(f.at)}</span></p><DocRef doc={f} files /></div>)}</Section> : null}
        {c.history?.length ? <Section title="History" count={c.history.length}><History events={c.history} /></Section> : null}
      </>}>
        {last && now ? <Section id="decision" title="To decide" className="mb-5">{last.payload?.change ? <p className={ITEM}>New dates: <strong className="num">{span(String(last.payload.starts_on), str(last.payload.ends_on))}</strong>, approved until now: <span className="num">{span(String(last.payload.was_from), str(last.payload.was_to))}</span>. {str(last.payload.note)}</p> : null}{now.request.action_code === 'VA21' ? <p className={ITEM}>Extra amount: <strong className="num">{fmtMoney(Number(last.payload?.amount), 'ETB')}</strong>. {str(last.payload?.reason)}</p> : null}<GateList approval={last} /></Section> : null}
        <Long c={c} />
        {last && !now ? <Section title="Last decision" className="mb-5"><GateList approval={last} /></Section> : null}
        <div id="checks"><Tracks c={c} own={myChecks.map((t) => t.id)} /></div>
        {c.advances?.length ? <Section title="Money still in this name" className="mb-5">{c.advances.map((a) => <div key={a.id} className={`${ITEM} flex flex-wrap items-center justify-between gap-2`}><span><span className="num">{a.ref}</span>, <strong className="num">{fmtMoney(a.balance, a.currency)}</strong> open</span><Action size="sm" label="Enter a late receipt or cash" operation="departure.receipt" base={{ advance_id: a.id }} description="The access stays closed. Another person checks what you enter." fields={[pick('kind', 'What', choose({ expense: 'Receipt found', cash: 'Cash returned' }), { required: true }), number('amount', `Amount (${a.currency})`), day('spent_on', 'Date on the paper', '', { required: true }), text('supplier', 'Paid to', '', { showIf: { field: 'kind', equals: 'expense' } }), text('receipt_no', 'Receipt number', '', { required: true }), pick('method', 'How it was paid', choose(METHODS), { defaultValue: 'cash' }), file('Receipt', { cls: 'FILE.C04', required: true })]} /></div>)}</Section> : null}
        {myCover.length ? <Section title="You are asked to stand in" className="mb-5">{myCover.map((x) => <div key={x.subject_id} className={ITEM}>{x.title}</div>)}</Section> : null}
        <div id="cover" />
        {c.covers && c.kind !== 'departure' && !c.closed_at ? <Covers c={c} can={!c.can.subject && (c.can.supervises || c.can.leads)} /> : null}
        {c.covers && c.kind === 'departure' && c.covers.length ? <Covers c={c} can={!c.can.subject && (c.can.supervises || c.can.leads)} /> : null}
        <Candidates c={c} />
        <Meeting c={c} />
        <Receipts c={c} />
        {c.trips?.length ? <Section title="Visits" count={c.trips.length} className="mb-5">{c.trips.map((t) => <div key={t.id} className={ITEM}><p className="font-semibold">{t.office} <span className="num font-normal text-muted">{t.ref}, {fmtDateTime(t.at)}, {t.by}</span></p><p>{t.outcome}</p>{t.total ? <p className="num text-muted">{fmtMoney(t.share, t.currency)} of {fmtMoney(t.total, t.currency)} in expense {t.expense}{t.cases > 1 ? `, shared by ${t.cases} cases` : ''}</p> : null}</div>)}</Section> : null}
        {c.money?.length ? <Section title="Money of this trip" count={c.money.length} className="mb-5">{c.money.map((m) => { const href = (c.can.acc || c.can.subject || c.can.mgt) && m.id ? subjectHref(m.type, m.id) : null; return <p key={m.ref} className={`${ITEM} flex flex-wrap items-center justify-between gap-2`}><span><span className="num text-muted">{m.ref}</span> {href ? <Link className={LINK} href={href}>{m.text}</Link> : m.text}</span><Badge tone={m.settled ? 'ok' : 'warn'}>{m.settled ? 'Settled' : 'Open'}</Badge></p>; })}</Section> : null}
        {c.notes?.filter((n) => n.kind !== 'minutes').length ? <Section title="Notes and steps" className="mb-5">{c.notes.filter((n) => n.kind !== 'minutes').map((n) => <div key={n.id} className={ITEM}><p className="text-muted">{n.by ?? 'The platform'}, <span className="num">{fmtDateTime(n.at)}</span></p><p className="whitespace-pre-wrap">{n.text}</p></div>)}</Section> : null}
      </Split>
    </>
  );
}

function CoverAnswer({ id, accepted }: { id: string; accepted: string | null }) {
  if (accepted) return <Badge tone="ok">You accepted</Badge>;
  return <div className="mt-2 flex flex-wrap gap-2 empty:hidden"><Action size="sm" variant="primary" label="I can do it" operation="cover.answer" base={{ cover_id: id, accept: true }} /><Action size="sm" label="I cannot" operation="cover.answer" base={{ cover_id: id, accept: false }} fields={[note('Why', true, 'reason')]} /></div>;
}

function facts(c: OfficeCase): Rows {
  const d = c.details ?? {}, l = c.leave, name = (k: string) => c.names?.[String(d[k])] ?? null, date = (k: string) => (d[k] ? fmtDate(String(d[k])) : null), time = (k: string) => (d[k] ? fmtDateTime(String(d[k])) : null);
  const common: Rows = [c.owner && !c.closed_at ? ['Owner', `${c.owner}${c.backup ? `, backup ${c.backup}` : ''}`] : null, c.project ? ['Project', <Link key="p" className={LINK} href={`/projects/${c.project.id}`}>{c.project.name}</Link>] : null, c.due_at && !['meeting'].includes(c.kind) ? ['Due', <span key="d" className={c.overdue ? 'num font-semibold text-danger' : 'num'}>{fmtDateTime(c.due_at)}</span>] : null, c.next_check_at && !c.closed_at ? ['Next follow-up', fmtDateTime(c.next_check_at)] : null, ['Opened', `${fmtDate(c.opened_at)}${c.requester ? ` by ${c.requester}` : ''}`]];
  const own: Rows = ((): Rows => {
    switch (c.kind) {
      case 'leave': return l ? [['Employee', c.person], ['Dates', span(l.starts_on, l.ends_on)], l.part !== 'full' ? ['Part', `${PARTS[l.part]}${l.from_time ? `, ${l.from_time.slice(0, 5)} to ${l.to_time?.slice(0, 5)}` : ''}`] : null, ['Kind', l.type], l.amount ? ['Counts as', amountOf(l.amount, l.unit ?? 'day')] : null, l.balance?.needed && l.balance.known ? ['Balance', `${amountOf(l.balance.available, l.balance.unit)} free, ${fmtNumber(l.balance.reserved)} approved ahead`] : null, ['Suggested stand-in', l.substitute], ['Reachable at', l.place], ['Reason', str(c.private?.reason)], l.urgent && !l.approved_at ? ['Note', 'Reported as urgent. The dates or the kind are not confirmed yet.'] : null] : [];
      case 'hiring': return [['Position', str(d.role)], ['Division', c.division], ['Place of work', str(d.location)], ['Needed from', date('starts_on')], ['Supervisor', name('supervisor_id')], ['Why', str(d.reason)], ['Equipment and access', str(d.resources)], ['Pay range and terms', str(c.private?.terms)]];
      case 'onboarding': return [['Employee', c.person], ['First day', date('started_on') ?? date('starts_on')], ['First day confirmed', d.started_on ? 'Yes' : 'Not yet'], ['Supervisor', name('supervisor_id')], ['First review', date('review_on') ?? (d.no_review ? 'The terms state none' : 'Date not recorded yet')], ['Equipment', str(d.equipment)], ['Access', str(d.access)], ['Agreed terms', str(c.private?.terms)]];
      case 'probation': return [['Employee', c.person], ['Review date', date('review_on')], ['Extended', d.extended ? 'Yes' : null]];
      case 'transfer': return [['Employee', c.person], ['New division', c.division], ['New supervisor', name('supervisor_id')], ['First day there', date('starts_on')], ['New job title', str(d.job_title)], ['Took effect', time('applied_at')], ['Reason', str(d.reason)]];
      case 'departure': return [['Employee', c.person], ['Access ends', time('effective_at')], ['Access ended', time('ended_at')], ['Reason', str(c.private?.reason)]];
      case 'correction': return [['Employee', c.person], ['From', str(c.private?.was)], ['To', str(c.private?.value)], ['Why', str(c.private?.reason) ?? str(d.reason)]];
      case 'letter_in': return [['From', str(d.sender)], ['Their reference', str(d.their_ref)], ['Received', time('received_at')], ['By', str(d.channel)], ['Checked by the owner', time('checked_at')], ['No answer needed', str(d.no_answer)]];
      case 'letter_out': return [['To', str(d.recipient)], ['Address', str(d.address)], ['Signature', d.signature === false ? 'Not needed' : 'Authorized signatory'], ['Released', d.approved_at ? `${time('approved_at')}${name('approved_by') ? ` by ${name('approved_by')}` : ''}` : null], ['Sent', d.sent_at ? `${time('sent_at')}, ${str(d.method)}` : null], ['Tracking', str(d.tracking)], ['Did not arrive', time('failed_at')], ['Delivered', time('delivered_at')]];
      case 'meeting': return [['Time', `${time('at')} to ${time('until')}`], ['Place', str(d.place)], ['Chair', name('chair_id')], ['Guests', str(d.guests)]];
      case 'notice': return [['Kind', d.type === 'policy' ? 'Company rule' : 'Notice'], ['Issued by', name('issuer_id')], ['Published', time('published_at')], ['Valid from', date('effective_on')], ['Confirm by', date('confirm_by')], ['Replaces', c.replaces], c.receipt?.acknowledged_at ? ['You confirmed', fmtDateTime(c.receipt.acknowledged_at)] : null, c.receipt?.question ? ['Your question', c.receipt.question] : null, c.receipt?.answer ? ['Answer', c.receipt.answer] : null];
      case 'travel': return [['Traveller', c.person], ['Where', str(d.destination)], ['Dates', span(String(d.starts_on), str(d.ends_on))], ['Why', str(d.purpose)], ['Expected result', str(d.result)], ['Expected cost', Number(d.cost) > 0 ? fmtMoney(Number(d.cost), str(d.currency)) : 'None'], ['Basis of the cost', str(d.cost_basis)], ['Advance', d.advance ? 'Asked for' : null], ['Purpose reached', d.reached ? { yes: 'Yes', partly: 'Partly', no: 'No' }[String(d.reached)] : null]];
      case 'supplies': return [['For', c.requester], ['Item', c.item ?? str(d.description)], ['Quantity', `${fmtNumber(Number(d.quantity))} ${str(d.unit) ?? ''}`], ['Used for', str(d.purpose)], c.can.store ? ['Free in stock', c.free?.length ? c.free.map((f) => `${f.location}: ${fmtNumber(f.free)}`).join(', ') : 'None'] : null, ['Given out as', d.issue_id ? <Link key="i" className={LINK} href={`/stock/issues/${String(d.issue_id)}`}>{c.issue_ref}</Link> : null], ['Purchase', d.request_id ? <Link key="r" className={LINK} href={`/purchasing/requests/${String(d.request_id)}`}>{str(d.request_ref)}</Link> : null]];
      case 'support': return [['Kind', SUPPORT_TYPES[String(d.type)]], ['Stops work', d.stops_work ? 'Yes' : null], ['Waiting for', str(d.waiting_for)]];
      case 'errand': return [['Office', str(d.office)], ['Must come back', str(d.result)], ['Take along', str(d.bring)], ['Cost limit', d.limit ? fmtMoney(Number(d.limit), 'ETB') : null], c.spent ? ['Spent so far', <span key="s" className={d.limit && Number(c.spent) > Number(d.limit) ? 'num font-semibold text-danger' : 'num'}>{fmtMoney(c.spent, 'ETB')}{d.limit && Number(c.spent) > Number(d.limit) ? ', above the limit' : ''}</span>] : null];
      case 'duty': return [['Process', c.process], ['Proof', d.needs_paper ? 'A paper is needed' : null]];
    }
  })();
  return [...own, ...common];
}

/** Texts that need the full width. */
function Long({ c }: { c: OfficeCase }) {
  const d = c.details ?? {};
  const rows = ([['notice', 'summary', 'What everybody must know'], ['meeting', 'agenda', 'Agenda'], ['travel', 'itinerary', 'Route, transport and nights'], ['duty', 'steps', 'What must be done'], ['support', 'text', 'What was reported'], ['probation', 'results', 'Results'], ['probation', 'dependencies', 'What held the person back'], ['probation', 'answer', 'Answer of the employee']] as const).filter(([k, f]) => k === c.kind && str(d[f]));
  const advice = c.kind === 'probation' ? str(c.private?.advice) : null;
  return <>{rows.map(([, f, label]) => <Section key={f} title={label} className="mb-5"><p className="px-4 py-3 whitespace-pre-wrap">{String(d[f])}</p></Section>)}{advice ? <Section title="Advice of the supervisor, for management" className="mb-5"><p className="px-4 py-3 whitespace-pre-wrap">{advice}</p></Section> : null}</>;
}

function Candidates({ c }: { c: OfficeCase }) {
  if (c.kind !== 'hiring' || !c.candidates) return null;
  const lead = c.reach === 'whole' && c.state === 'open', d = c.details ?? {};
  return (
    <Section title="Candidates" count={c.candidates.length} className="mb-5">{c.candidates.length ? c.candidates.map((k) => {
      const active = lead && !['not_selected', 'withdrawn', 'appointed'].includes(k.stage), heard = k.interviews.some((i) => i.answered_at), base = { candidate_id: k.id };
      return (
        <div key={k.id} className={ITEM}>
          <div className="flex flex-wrap items-start justify-between gap-2"><div><p className="num text-muted">{k.ref}</p><p className="font-semibold">{k.name}</p><p className="text-muted">{[k.contact, k.source].filter(Boolean).join(' · ')}</p>{k.private_note ? <p>Private: {k.private_note}</p> : null}{k.reason ? <p>{k.reason}</p> : null}</div><Badge tone={['selected', 'appointed'].includes(k.stage) ? 'ok' : 'neutral'}>{STAGES[k.stage]}</Badge></div>
          {k.interviews.map((i) => <div key={i.id} className="mt-2 rounded-sm bg-ground px-3 py-2"><p><span className="num">{fmtDateTime(i.at)}</span>, {i.person}{i.place ? `, ${i.place}` : ''}</p><p className="text-muted">Look at: {i.criteria}</p>{i.answered_at ? <p>{{ yes: 'Recommends', no: 'Does not recommend', unsure: 'Is not sure' }[i.advice ?? ''] ?? ''}: {i.feedback}</p> : i.mine && c.state === 'open' ? <Action size="sm" variant="primary" label="Record what I saw" operation="interview.answer" base={{ interview_id: i.id }} fields={[pick('advice', 'Your advice', choose({ yes: 'Yes', no: 'No', unsure: 'Not sure' }), { required: true }), note('What you saw, for each point', true, 'feedback')]} /> : <p className="text-muted">No notes yet</p>}</div>)}
          {active ? <div className="mt-2 flex flex-wrap gap-2 empty:hidden">
            {k.stage === 'selected' ? (c.can.mgt ? <Action size="sm" variant="primary" label="Confirm the appointment" operation="candidate.appoint" base={base} redirectTo="/office/cases/{case_id}" description="This registers the person without any access. The preparation list opens next." fields={[text('email', 'Email for the login', '', { required: true }), ...startFields({ supervisor: str(d.supervisor_id), location: str(d.location) }), check('not_same', 'An employee with this name exists, and this is another person')]} /> : null) : <>
              <Action size="sm" label="Plan an interview" operation="interview.plan" base={base} fields={[person('interviewer_id', 'Interviewer'), moment('at', 'When'), text('place', 'Where'), note('What to look at', true, 'criteria')]} />
              {c.can.mgt ? <Action size="sm" variant="primary" label="Select" operation="candidate.select" base={base} disabledReason={heard ? null : 'No interview notes yet.'} fields={[note('Why this person', true, 'reason')]} /> : null}</>}
            <Action size="sm" variant="quiet" label="Change status" operation="candidate.stage" base={base} fields={[pick('stage', 'Status', choose({ shortlist: 'Shortlisted', not_selected: 'Not selected', withdrawn: 'Withdrawn' }), { required: true }), note('Reason', true, 'reason')]} />
          </div> : null}
        </div>);
    }) : <Empty>No candidate is registered yet.</Empty>}</Section>
  );
}

function Meeting({ c }: { c: OfficeCase }) {
  if (c.kind !== 'meeting') return null;
  const minutes = (c.notes ?? []).filter((n) => n.kind === 'minutes'), last = minutes[0], done = c.state === 'done';
  const actions = (last?.data.actions as Array<{ title: string; result: string; person_id?: string; due_on?: string }> | undefined) ?? [];
  return <>
    <Section title="Invited" count={c.attendees?.length} className="mb-5">{c.attendees?.map((a) => <p key={a.id} className={`${ITEM} flex flex-wrap items-start justify-between gap-2`}><span>{a.name}{a.note ? <span className="text-muted"> · {a.note}</span> : null}</span>{a.present !== null ? <Badge tone={a.present ? 'ok' : 'neutral'}>{a.present ? 'Was there' : 'Was not there'}</Badge> : <Badge tone={a.answer === 'yes' ? 'ok' : a.answer === 'no' ? 'danger' : 'neutral'}>{a.answer === 'yes' ? 'Comes' : a.answer === 'no' ? 'Cannot come' : 'No answer yet'}</Badge>}</p>)}</Section>
    {last ? <Section title={done ? 'Minutes' : 'Draft minutes, not confirmed'} className="mb-5"><p className="border-b border-rule px-4 py-3 whitespace-pre-wrap">{last.text}</p>{last.data.open_points ? <p className="border-b border-rule px-4 py-3 whitespace-pre-wrap"><strong>Open points:</strong> {String(last.data.open_points)}</p> : null}<p className="px-4 py-2 text-sm text-muted">Written by {last.by}, <span className="num">{fmtDateTime(last.at)}</span>{minutes.length > 1 ? `, version ${minutes.length}` : ''}</p>
      {!done ? actions.map((a, i) => <p key={i} className={ITEM}><span className="font-semibold">{a.title}</span>: {a.result}{a.due_on ? <span className="num text-muted"> · until {fmtDate(a.due_on)}</span> : null}</p>) : null}</Section> : null}
    {c.tasks?.length ? <Section title="Work from this meeting" count={c.tasks.length} className="mb-5">{c.tasks.map((t) => <p key={t.id} className={`${ITEM} flex flex-wrap items-start justify-between gap-2`}><span><span className="num text-muted">{t.ref}</span> {t.readable ? <Link className={LINK} href={`/tasks/${t.id}`}>{t.title}</Link> : t.title}</span><StateBadge kind="task" state={t.state} /></p>)}</Section> : null}
  </>;
}

function Receipts({ c }: { c: OfficeCase }) {
  if (!c.receipts?.length) return null;
  const n = c.receipts.filter((r) => r.at).length;
  return <Section title={`Confirmed by ${n} of ${c.receipts.length}`} className="mb-5">{c.receipts.map((r) => <div key={r.person_id} className={ITEM}><div className="flex flex-wrap items-start justify-between gap-2"><span className="font-semibold">{r.name}</span>{r.at ? <span className="num text-ok">Read {fmtDateTime(r.at)}</span> : r.withdrawn ? <span className="text-muted">Not asked any more</span> : <span className="text-muted">Not confirmed</span>}</div>
    {r.question ? <p>Question: {r.question}</p> : null}{r.answer ? <p>Answer: {r.answer}</p> : r.question && c.can.leads ? <Action size="sm" variant="primary" label="Answer" operation="memo.reply" base={{ case_id: c.id, person_id: r.person_id }} fields={[note('Answer', true, 'answer')]} /> : null}</div>)}</Section>;
}
