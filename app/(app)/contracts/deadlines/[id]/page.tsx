import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDateTime } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { PARTIES, PROOFS, UNITS, type ClockDetail } from '@/lib/contracts';
import { Action } from '@/components/action';
import { History } from '@/components/decision';
import { DocRef, LINK, note, text } from '@/components/engineering/shared';
import { paper } from '@/components/buying/shared';
import { noticeFields } from '@/components/contracts/fields';
import { Calculation, ITEM, moment, NoticeRow, projectLink } from '@/components/contracts/shared';
import { isId, List } from '@/components/stock/shared';
import { Badge, Facts, Notice, PageHeader, Section, Split, StateBadge } from '@/components/ui/display';
import { StepPanel } from '@/components/buying/steps';

export const metadata = { title: 'Contract deadline' };

export default async function DeadlinePage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = isId(id) ? await read<ClockDetail | null>('get_com_clock', { p_id: id }) : null;
  if (!d) notFound();
  const { clock: k, term: t, can, me } = d;
  const at = k.due_at ?? k.earliest_at;
  const verify = can.verify && (k.state === 'unverified' || Boolean(k.recheck)) && d.triggers.some((x) => x.by_id !== me.id);
  const live = ['unverified', 'running'].includes(k.state);
  const waiting = d.notices.find((n) => !['served', 'cancelled'].includes(n.state));
  const step = k.state === 'done' ? 'This deadline was met. Its proof is kept here.' : k.state === 'ended' ? 'This deadline no longer runs.' : !d.triggers.length ? 'Enter when the time started.' : verify ? 'Confirm which starting time counts.' : waiting ? 'Finish the notice and prove its delivery.' : can.notice && !d.notices.length ? 'Prepare the notice.' : k.state === 'unverified' ? 'Somebody other than the recorder confirms the starting time.' : can.done ? 'Record how this deadline was met.' : `${k.owner} meets this deadline.`;
  const first = live && !d.triggers.length, prepare = live && !first && !verify && !waiting && can.notice && !d.notices.length;
  return (
    <>
      <div><PageHeader back={{ href: '/contracts', label: 'Contracts' }} kicker={<><span className="num">{k.ref}</span> · clause {t.clause} · {projectLink(k.project_id, k.project)}</>} title={t.title} state={<StateBadge kind="com_clock" state={k.state} />} />
        {live && k.state === 'unverified' && at ? <Notice tone="danger" title={`It could end on ${fmtDateTime(at)}`}>The starting time is not confirmed. Until then the earliest possible date counts.</Notice> : null}
        {live && k.missed ? <Notice tone="danger" title="The time has passed">Act now anyway, and ask the contract approver what this means. The app does not decide that a right is lost.</Notice> : null}
        {k.recheck ? <Notice tone="warn" title="Check the date again">{k.recheck}</Notice> : null}</div>
      <StepPanel text={step} idle={!live} mine={live && Boolean(first ? can.trigger : verify || (waiting && (can.notice || can.done)) || prepare || (k.state === 'running' && can.done))}
        to={live && !first && (verify ? { href: '#times', label: 'Compare the starting times' } : waiting && { href: `/contracts/notices/${waiting.id}`, label: 'Open the notice' })}>
        {can.notice ? <Action label="Prepare a notice" variant={prepare ? 'primary' : 'secondary'} operation="notice.save" base={{ clock_id: id }} redirectTo="/contracts/notices/{notice_id}" description="It does not have to wait for the price or for the confirmed date." fields={noticeFields({ project: k.project_id, recipients: [Object.fromEntries(Object.entries({ address: t.address, channel: t.channel, proof: t.proof }).filter(([, v]) => v)) as Record<string, string>] })} /> : null}
        {can.done ? <Action label="It was done" variant={!first && !prepare && k.state === 'running' ? 'primary' : 'secondary'} operation="clock.done" base={{ clock_id: id }} fields={[moment('done_at', 'Done at'), note('What was done'), paper('Proof', { project: k.project_id, cls: 'FILE.A06', required: true })]} /> : null}
        {can.trigger ? <Action label={d.triggers.length ? 'Add another possible time' : 'Enter the starting time'} variant={first ? 'primary' : 'secondary'} operation="clock.trigger" base={{ clock_id: id }} fields={[moment('at', 'The time started at'), text('basis', 'How you know', '', { required: true }), paper('Proof', { project: k.project_id, cls: 'FILE.A06' })]} /> : null}
        {can.end ? <Action label="It no longer applies" operation="clock.end" base={{ clock_id: id }} fields={[note('Reason')]} /> : null}
      </StepPanel>
      <Split side={<>
        <Section title="Rule of the contract" className="mb-5"><blockquote className="border-b border-rule px-4 py-3">{t.source_text}</blockquote><Facts items={[['Meaning', t.meaning], ['Who', PARTIES[t.party]], ['Time allowed', t.interval_unit ? `${t.interval_value} ${UNITS[t.interval_unit].toLowerCase()}` : null], ['Starts with', t.trigger_event], ['Starting day', t.interval_unit && t.interval_unit !== 'hours' ? t.include_first ? 'Counts' : 'Does not count' : null], ['Closes at', t.cutoff ? `${t.cutoff.slice(0, 5)}, ${t.time_zone}` : null], ['Calendar', t.calendar_name], ['Must contain', t.required_content], ['Sent by', t.channel], ['Sent to', t.address], ['Proof', PROOFS[t.proof]], ['Clause', `${t.clause}${t.page ? `, page ${t.page}` : ''}, version ${t.version}`]]} /></Section>
        <Section title="History" count={d.history.length}><History events={d.history} /></Section>
      </>}>
        <Section title="Details" className="mb-5"><Facts items={[[k.state === 'done' ? 'Was due' : 'Due', k.due_at ? <strong key="d" className="num">{fmtDateTime(k.due_at)}</strong> : 'Not confirmed'], ['Done at', k.done_at ? fmtDateTime(k.done_at) : null], ['How', k.done_note], ['Followed by', k.owner], ['Backup', k.backup], ['Confirmed by', k.verified_by_name], ['Because', k.basis], ['Contract', <Link key="c" className={LINK} href={`/contracts/${k.contract_id}`}>{k.contract}</Link>], ['Belongs to', k.event_id ? <Link key="e" className={LINK} href={`/contracts/events/${k.event_id}`}>{k.event}</Link> : null], ['Proof', k.document ? <DocRef key="p" doc={k.document} files /> : null]]} /></Section>
        <Section id="times" title="Starting times" count={d.triggers.length} className="mb-5"><List rows={d.triggers} empty="No starting time is recorded. Without it no date can be calculated.">{(x) => <div key={x.id} className={`${ITEM} flex flex-wrap items-start justify-between gap-3`}>
          <div className="min-w-0 flex-1 basis-56"><p className="num font-semibold">{fmtDateTime(x.at)}</p><p>{x.basis}</p><p className="text-muted">Recorded by {x.by}</p><DocRef doc={x.document} files />{x.due ? <div className="mt-2"><p className="num font-semibold">Ends {fmtDateTime(x.due.due_at)}</p><Calculation steps={x.due.steps} /></div> : null}</div>
          <div className="ml-auto flex flex-col items-end gap-2">{x.chosen ? <Badge tone="ok">This one counts</Badge> : null}{can.verify && x.by_id !== me.id && (!x.chosen || k.recheck) ? <Action size="sm" variant="primary" label="This one counts" title={`Started ${fmtDateTime(x.at)}`} operation="clock.verify" base={{ clock_id: id, trigger_id: x.id }} description="Compare it with the clause and the proof. The date is calculated from it." fields={[note('Why this time counts', true, 'basis')]} /> : null}</div></div>}</List></Section>
        {d.notices.length ? <Section title="Notices" count={d.notices.length} className="mb-5">{d.notices.map((n) => <NoticeRow key={n.id} n={n} />)}</Section> : null}
      </Split>
    </>
  );
}
