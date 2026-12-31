import Link from 'next/link';
import { notFound, redirect } from 'next/navigation';
import { fmtDate, fmtNumber } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { COST_GROUPS, COST_STAGES, type ClaimDetail } from '@/lib/contracts';
import { Action } from '@/components/action';
import { History } from '@/components/decision';
import { DocRef, LINK, pick, text } from '@/components/engineering/shared';
import { money, MoneyFigures, paper } from '@/components/buying/shared';
import { choices, days, ITEM, Offers, projectLink, submissionFields } from '@/components/contracts/shared';
import { day, isId, List, number } from '@/components/stock/shared';
import { Badge, PageHeader, Section, Split, StateBadge } from '@/components/ui/display';
import { about, Decisions, StepPanel } from '@/components/buying/steps';

export const metadata = { title: 'Claim' };

export default async function ClaimPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = isId(id) ? await read<ClaimDetail | null>('get_com_claim', { p_id: id }) : null;
  if (!d) notFound();
  const { claim: k, me, can, totals: t } = d;
  if (k.kind === 'against') redirect(`/contracts/events/${k.event_id}#claim-${k.id}`);
  const project = k.project_id; const time = k.kind === 'time';
  const [activities, sources] = await Promise.all([can.assess ? choices('activities', project) : [], can.cost ? choices('sources', project) : []]);
  const f = d.offers[0]; const a = d.assessments[0];
  const value = (n: number) => (time ? days(n) : money(n, k.currency));
  const reviews = d.offers.flatMap((o) => [o.review, ...(o.replies ?? []).map((r) => r.review)]);
  const ready = time ? Boolean(a) : d.costs.length > 0;
  const step = k.state === 'closed' ? k.outcome ?? 'This claim is closed.' : !ready ? time ? 'Compare the delay with the approved schedule.' : 'Record each cost on the contract page, then put them together here.' : !f || ['cancelled', 'returned', 'superseded'].includes(f.state) ? 'Send it to the client.' : ['review', 'signing'].includes(f.state) ? 'It is being checked and signed.' : f.state === 'signed' ? 'Send it and record the proof.' : Number(t?.undecided) ? `The client has not decided on ${value(Number(t?.undecided))}.` : 'The client decided on everything.';
  const phase = k.state === 'closed' ? 'closed' : !ready ? 'work' : !f || ['cancelled', 'returned', 'superseded'].includes(f.state) ? 'offer' : f.state === 'signed' ? 'send' : 'wait';
  const gross = d.costs.reduce((x, c) => x + Number(c.gross), 0); const supported = d.costs.reduce((x, c) => x + Number(c.supported), 0);
  return (
    <>
      <PageHeader back={{ href: '/contracts', label: 'Contracts' }} kicker={<><span className="num">{k.ref}</span> · {time ? 'More time' : 'Extra cost'} · {projectLink(project, k.project)} · <Link className={LINK} href={`/contracts/events/${k.event_id}`}>{k.event}</Link></>} title={k.title} state={<StateBadge kind="com_check" state={k.state} />} />
      <StepPanel text={step} reviews={reviews} idle={phase === 'closed' || Boolean(f && ['sent', 'answered'].includes(f.state) && !Number(t?.undecided))} mine={Boolean((phase === 'work' && (can.assess || can.cost)) || (phase === 'offer' && can.submit) || (phase === 'send' && can.send))}
        to={phase === 'send' && f ? { href: `#offer-${f.id}`, label: 'Go to the submission' } : phase === 'work' && !time && can.cost && !sources.length && { href: `/contracts/${k.contract_id}`, label: 'Open the contract' }}>
        {can.assess ? <Action label={a ? 'Assess it again' : 'Assess the time'} variant={ready ? 'secondary' : 'primary'} operation="claim.time" base={{ claim_id: id }} description="Extra money does not give time. Days that the schedule can absorb, or that we already won back, are taken off." fields={[
          day('from_on', 'Delay from', a?.from_on, { required: true }), day('to_on', 'Delay to', a?.to_on, { required: true }), text('cause', 'Cause', a?.cause, { type: 'textarea', required: true }), number('local_days', 'Days the activity was late', a?.local_days), text('allowance_days', 'Days the schedule can absorb', a?.allowance_days, { type: 'number' }), text('recovered_days', 'Days won back', a?.recovered_days, { type: 'number' }), number('requested_days', 'Days we ask for in all', a?.requested_days), text('difference_note', 'Why we ask for another number', a?.difference_note, { help: 'Needed if it differs from the calculation.' }),
          pick('day_unit', 'Counted in', [{ value: 'calendar', label: 'Calendar days' }, { value: 'working', label: 'Working days' }], { required: true, defaultValue: a?.day_unit ?? 'calendar' }), text('milestone', 'Milestone that moves', a?.milestone, { required: true }), ...(activities.length ? [pick('activity_id', 'Activity', activities)] : []), text('schedule', 'Approved schedule and its revision', a?.schedule, { required: true }), day('cutoff_on', 'State of the schedule on', a?.cutoff_on, { required: true }), text('method', 'How it was compared', a?.method, { type: 'textarea', required: true }), text('mitigation', 'What we did to reduce it', a?.mitigation, { type: 'textarea' }), text('overlap_note', 'How it relates to other delays at the same time', a?.overlap_note, { type: 'textarea', help: 'Needed if another delay covers the same days. The same day is not counted twice.' }), paper('Comparison of the schedules', { project, cls: 'FILE.A18', required: true })]} /> : null}
        {can.cost && sources.length ? <Action label={d.costs.length ? 'Change the costs' : 'Put the costs together'} variant={ready ? 'secondary' : 'primary'} operation="claim.cost" base={{ claim_id: id }} description="A part that is already paid through a change or another claim is taken off by the app." fields={[{ name: 'lines', label: 'Costs', type: 'rows', required: true, defaultRows: d.costs.length ? d.costs.map((c) => ({ source_id: c.source_id, amount: String(c.gross), basis: c.basis })) : [{}], columns: [{ name: 'source_id', label: 'Recorded cost', options: sources }, { name: 'amount', label: `Part caused by this event (${k.currency})` }, { name: 'basis', label: 'How that part is found' }] }]} /> : null}
        {can.submit && ready && !(f && ['review', 'signing', 'signed'].includes(f.state)) ? <Action label={f && ['sent', 'answered'].includes(f.state) ? 'Prepare a new revision' : 'Prepare the submission'} variant={phase === 'offer' ? 'primary' : 'secondary'} operation="submission.save" base={{ claim_id: id }} fields={await submissionFields({ project, me: me.id, money: !time, cls: 'FILE.A18' })} /> : null}
      </StepPanel>
      <Split side={
        <Section title="History" count={d.history.length}><History events={d.history} /></Section>
      }>
        <Decisions items={d.offers.flatMap((o) => [about(o.review, `offer-${o.id}`), ...(o.replies ?? []).map((r) => about(r.review, `reply-${r.id}`))])} />
        {t ? <Section className="mb-5"><MoneyFigures items={[['asked for', value(t.asked)], ['accepted', value(t.accepted)], ['not decided', value(t.undecided)], ...(Number(t.rejected) ? [['refused', value(t.rejected), true] as [string, React.ReactNode, boolean]] : []), ...(Number(t.withdrawn) ? [['given up', value(t.withdrawn)] as [string, React.ReactNode]] : [])]} /></Section> : null}
        {time ? <Section title="Assessments" count={d.assessments.length} className="mb-5"><List rows={d.assessments} empty="The effect on the schedule is not assessed yet.">{(x) => <div key={x.id} className={ITEM}><div className="flex flex-wrap items-start justify-between gap-3"><p className="font-semibold">{x.cause} <span className="num font-normal text-muted">{fmtDate(x.from_on)} to {fmtDate(x.to_on)}</span></p><Badge tone="info">{x.requested_days} {x.day_unit} {x.requested_days === 1 ? 'day' : 'days'}</Badge></div><p className="num">{x.local_days} late − {x.allowance_days} absorbed − {x.recovered_days} won back = <strong>{days(x.impact_days)}</strong> on {x.milestone}</p>{x.difference_note ? <p>{x.difference_note}</p> : null}{x.overlap_note ? <p>{x.overlap_note}</p> : null}{x.mitigation ? <p>{x.mitigation}</p> : null}<p className="num text-muted">{x.schedule}, state of {fmtDate(x.cutoff_on)}. {x.method}. {x.by}</p><DocRef doc={x.document} files /></div>}</List></Section>
          : me.money ? <Section title="Costs" count={d.costs.length} className="mb-5"><List rows={d.costs} empty="No cost is added yet.">{(c) => <div key={c.source_id} className={`${ITEM} flex flex-wrap items-start justify-between gap-3`}><div className="min-w-0 flex-1 basis-56"><p className="font-semibold">{c.what} <span className="num font-normal text-muted">{c.record_no}, {COST_GROUPS[c.group]}{c.stage === 'forecast' ? `, ${COST_STAGES.forecast.toLowerCase()}` : ''}</span></p><p>{c.basis}</p>{c.elsewhere.map((e, i) => <p key={i} className="num text-muted">{money(e.amount, k.currency)} already in {e.ref}</p>)}{Number(c.reduced) ? <p className="num text-muted">Lowered by {money(c.reduced, k.currency)}</p> : null}<DocRef doc={c.document} files /></div><p className="num ml-auto text-right"><span className="font-semibold">{money(c.supported, k.currency)}</span>{Number(c.supported) !== Number(c.gross) ? <span className="block text-muted">of {fmtNumber(c.gross)}</span> : null}</p></div>}</List>{d.costs.length ? <p className="num px-4 py-3 text-sm">{money(gross, k.currency)} in all, {money(gross - supported, k.currency)} taken off as already recovered, <strong>{money(supported, k.currency)} to ask for</strong></p> : null}{can.cost && !sources.length ? <p className="px-4 py-3 text-sm"><Link className={LINK} href={`/contracts/${k.contract_id}`}>Record the costs on the contract page first</Link></p> : null}</Section> : null}
        <Offers rows={d.offers} me={me} can={{ send: can.send, reply: can.reply }} project={project} contract={k.contract_id} cls="FILE.A18" kind={time ? 'days' : 'money'} />
      </Split>
    </>
  );
}
