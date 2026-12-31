import type { Metadata } from 'next';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDate, fmtDateTime, fmtMoney, fmtNumber } from '@/lib/format';
import { read } from '@/lib/core/queries';
import type { GrowthFunction, Measure, MeasureSum, Revision } from '@/lib/growth/types';
import type { FieldSpec, Option } from '@/components/action';
import { Buttons, Decision, Do, ModeBadge, file, isOpen, lines, many, waitsFor } from '@/components/growth/shared';
import { person } from '@/components/contracts/shared';
import { History } from '@/components/decision';
import { DocRef, LINK, note, pick, text } from '@/components/engineering/shared';
import { choices, day, number } from '@/components/stock/shared';
import { Badge, Empty, Facts, NextStep, PageHeader, Row, Section, Split, StateBadge } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Optional function' };

function requestFields(kind: 'trial' | 'use', people: Option[], places: Option[], v?: Revision): FieldSpec[] {
  const area = (name: string, label: string, value?: string | null, help?: string): FieldSpec => ({ name, label, type: 'textarea', required: true, defaultValue: value ?? '', help });
  return [
    area('problem', 'What goes wrong today', v?.problem), lines('cases', 'Real cases', { required: true, defaultValue: v?.cases.join('\n') ?? '' }), area('effort', 'Time or money it costs now', v?.effort), area('gain', 'What should get better', v?.gain),
    area('evidence', 'How you will measure it', v?.evidence), area('workflows', 'What it touches in the rest of the platform', v?.workflows), area('stop_rule', 'What stops it at once', v?.stop_rule),
    person('pilot_owner_id', 'Who answers for it', v?.pilot_owner_id), person('alternate_id', 'Alternate', v?.alternate_id, { required: kind === 'use' }), person('cost_owner_id', 'Who answers for the cost', v?.cost_owner_id),
    many('people', 'People who take part', people, { required: true, defaultValue: v?.people ?? [], help: 'Only these people can work with it.' }), many('location_ids', 'Places', places, { defaultValue: v?.location_ids ?? [] }), lines('products', 'Products or projects', { defaultValue: v?.products.join('\n') ?? '' }),
    day('starts_on', 'First day', undefined, { required: true }), day('ends_on', kind === 'trial' ? 'Last day' : 'Last day, if there is one', undefined, { required: kind === 'trial' }),
    text('funding_amount', 'Money needed', v?.funding_amount, { type: 'number', help: 'Leave empty when no money is needed. Finance decides too when there is an amount.' }), text('currency', 'Currency', v?.currency ?? 'ETB'), text('funding_ref', 'Reference of the budget', v?.funding_ref),
  ];
}

export default async function GrowthFunctionPage({ params }: { params: Promise<{ code: string }> }) {
  const { code } = await params;
  const d = /^EX\d\d$/.test(code) ? await read<GrowthFunction | null>('get_growth', { p_code: code }) : null;
  if (!d) notFound();
  const [people, places] = await Promise.all([choices('people'), choices('places')]);
  const now = d.revisions.find((r) => r.id === d.revision_id), latest = d.revisions[0], base = { record_id: d.record_id }, wait = isOpen(d.approval), can = d.can, asks = d.full || can.manage;
  const redo = latest?.state === 'returned' ? latest : undefined;
  return (
    <>
      <PageHeader back={{ href: '/growth', label: 'Optional functions' }} kicker={<span className="num">{d.ref ?? d.code}</span>} title={d.title} state={<ModeBadge mode={d.mode} />} actions={<>
        {can.propose && d.mode !== 'on' ? <Do op="growth.propose" kit={`propose.${d.code}`} variant={d.mode === 'off' ? 'primary' : undefined} base={{ code: d.code, kind: 'trial' }} label={redo ? 'Correct the request' : 'Ask for a trial'} title={`${d.title}: ask for a trial`} description="Management decides on fixed people, places and dates." fields={requestFields('trial', people, places, redo ?? now)} /> : null}
        {can.propose && can.use ? <Do op="growth.propose" base={{ code: d.code, kind: 'use' }} label="Ask for continued use" title={`${d.title}: continued use`} description="Management compares the results below with the way of working before." fields={requestFields('use', people, places, now)} /> : null}
        {can.stop ? <Do op="growth.stop" base={base} variant="danger" label="Stop it now" title={`Stop ${d.title}`} description="People can still read the records. Nobody can add to them." fields={[note('Why it stops', true, 'reason')]} /> : null}
      </>}><p className="max-w-3xl text-sm text-muted">{d.purpose}</p></PageHeader>
      <Next d={d} waits={waitsFor(d.approval)} />
      {wait ? <Decision approval={d.approval} title="Decision on the request" /> : null}
      {wait && can.manage && d.record_id ? <Buttons><Do op="growth.defer" base={base} label="Put it off" title="Put the request off" fields={[note('Why', true, 'reason'), day('review_on', 'Look again on', undefined, { required: true })]} /></Buttons> : null}
      <Split sideLabel="This function" side={<>
        {d.activation ? <Section title="In use since"><Facts items={[['Started', fmtDateTime(d.activation.started_at)], ['By', d.activation.started_by_name], ['Release', d.activation.release.readable ? <Link key="r" className={LINK} href={`/rollout/${d.activation.release.id}`}>{d.activation.release.ref} {d.activation.release.title}</Link> : d.activation.release.ref], ['Stopped', d.activation.stopped_at ? fmtDateTime(d.activation.stopped_at) : null], ['Stopped by', d.activation.stopped_by_name], ['Reason', d.activation.stop_reason]]} /></Section> : null}
        {d.restarts.length ? <Section title="Earlier stops">{d.restarts.map((r) => <Row key={r.id}><p>{r.stop_reason}</p><p className="text-muted">Settled: {r.settled}. {r.restarted_by_name}, {fmtDate(r.restarted_at)}</p></Row>)}</Section> : null}
        <Section title="History">{d.history.length ? <History events={d.history} /> : <Empty>Nothing has happened yet.</Empty>}</Section>
      </>}>
        {now ? <Request r={now} title={d.mode === 'on' || d.mode === 'stopped' ? 'What is approved' : 'Last approved request'} /> : null}
        {latest && latest.id !== now?.id ? <Request r={latest} title="Latest request" /> : null}
        {!latest ? <Section title="Request"><Empty>{asks ? 'Nobody has asked for this function. A request names the problem, the people, the dates and what stops it.' : 'The details are open to management and to the people who take part.'}</Empty></Section> : null}
        {now ? <Results d={d} /> : null}
      </Split>
    </>
  );
}

function Next({ d, waits }: { d: GrowthFunction; waits: string | null }) {
  const { can } = d, base = { record_id: d.record_id }, start = <Do op="growth.activate" base={base} variant="primary" label="Switch it on" title={`Switch on ${d.title}`} description="The release must be in use and newer than the approval." fields={[pick('release_id', 'Release that brings it', d.releases, { required: true })]} />;
  if (d.mode === 'stopped') return <NextStep mine={can.manage} holder={can.manage ? null : 'management'} label="Stopped" text={d.activation?.stop_reason ?? 'It is stopped.'}>{can.manage ? <Do op="growth.restart" base={base} variant="primary" label="Start again" title={`Start ${d.title} again`} fields={[note('How the reason was settled', true, 'settled')]} /> : null}</NextStep>;
  if (waits) return <NextStep text="The request waits for a decision." holder={waits} />;
  if (d.mode === 'approved') return d.releases.length ? <NextStep mine={can.manage} holder={can.manage ? null : 'management'} text="Approved. Switch it on with its release.">{can.manage ? start : null}</NextStep> : <NextStep mine={can.manage} holder={can.manage ? null : 'management'} text="Approved. Before people use it, a new release must pass its checks and go live."><Link className={LINK} href="/rollout">Open Rollout</Link></NextStep>;
  if (d.mode === 'over') return <NextStep mine={can.measure} text="The trial is over. Record the results, then ask for continued use or leave it off." />;
  if (d.mode === 'on') return <NextStep idle text="In use by the people named below." />;
  return <NextStep idle text={d.mode === 'deferred' ? 'Put off by management.' : d.mode === 'rejected' ? 'Refused. A new request needs new reasons.' : 'Off. Nobody can use it.'} />;
}

function Request({ r, title }: { r: Revision; title: string }) {
  return (
    <Section title={title} action={<StateBadge kind="ex_revision" state={r.state} />}>
      <Facts items={[
        ['Problem', r.problem], ['Cases', <ul key="c" className="list-disc pl-4">{r.cases.map((x) => <li key={x}>{x}</li>)}</ul>], ['Effort today', r.effort], ['Expected gain', r.gain], ['How it is measured', r.evidence], ['It touches', r.workflows], ['It stops when', r.stop_rule],
        [r.kind === 'trial' ? 'Trial' : 'Use', <span key="d" className="num">{fmtDate(r.starts_on)}{r.ends_on ? ` to ${fmtDate(r.ends_on)}` : ', no end'}</span>], ['Owner', r.pilot_owner_name], ['Alternate', r.alternate_name], ['Cost owner', r.cost_owner_name], ['People', r.people_names?.join(', ')], ['Places', r.places.join(', ')], ['Products or projects', r.products.join(', ')],
        ['Money', r.funding_amount ? `${fmtMoney(r.funding_amount, r.currency)}, ${r.funding_ref}` : 'None'], ['Asked by', r.proposed_by_name], ['Decided', r.decided_at ? `${r.decided_by_name ?? ''} ${fmtDate(r.decided_at)}`.trim() : null], ['Note', r.reason],
      ]} />
    </Section>
  );
}

const rate = (s: MeasureSum) => (s.cases ? `${fmtNumber(s.minutes_per_case)} minutes` : 'No eligible records');
function Results({ d }: { d: GrowthFunction }) {
  const cell = 'px-4 py-2 text-right num', lines: Array<[string, (s: MeasureSum) => string]> = [['Cases', (s) => fmtNumber(s.cases) || '0'], ['Time for one case', rate], ['Corrections', (s) => (s.cases ? fmtNumber(s.corrections) || '0' : 'No eligible records')], ['Not solved', (s) => (s.cases ? fmtNumber(s.unresolved) || '0' : 'No eligible records')]];
  return (
    <Section title="Results" count={d.measures.length} action={d.can.measure ? <Do op="growth.measure" size="sm" base={{ record_id: d.record_id }} label="Record results" title="Record results" description="Record both ways of working, so that management can compare them." fields={[
      pick('basis', 'Which way of working', [{ value: 'before', label: 'As before' }, { value: 'trial', label: 'With this function' }], { required: true }), day('from_on', 'First day', undefined, { required: true }), day('to_on', 'Last day', undefined, { required: true }), number('cases', 'Cases'), number('handling_minutes', 'Minutes of work, all cases'), number('checking_minutes', 'Minutes of checking'), number('support_minutes', 'Minutes of support'), number('corrections', 'Corrections'), number('unresolved', 'Cases not solved'),
      text('operating_cost', 'Running cost', '', { type: 'number' }), text('currency', 'Currency', 'ETB'), note('Note', false), file('document_id', 'Evidence'),
    ]} /> : null}>
      <div className="overflow-x-auto"><table className="w-full text-sm"><caption className="sr-only">Before and with this function</caption><thead><tr className="border-b border-rule text-left text-muted"><th scope="col" className="px-4 py-2 font-medium">Compared</th><th scope="col" className={`${cell} font-medium`}>As before</th><th scope="col" className={`${cell} font-medium`}>With this function</th></tr></thead>
        <tbody>{lines.map(([label, f]) => <tr key={label} className="border-b border-rule"><th scope="row" className="px-4 py-2 text-left font-normal">{label}</th><td className={cell}>{f(d.before)}</td><td className={`${cell} font-semibold`}>{f(d.trial_sum)}</td></tr>)}</tbody></table></div>
      {d.measures.map((x: Measure) => <Row key={x.id}><div className="flex flex-wrap items-center gap-2"><Badge tone={x.basis === 'trial' ? 'info' : 'neutral'}>{x.basis === 'trial' ? 'With this function' : 'As before'}</Badge><span className="num">{fmtDate(x.from_on)} to {fmtDate(x.to_on)}</span><span className="num text-muted">{x.cases} cases, {x.handling_minutes + x.checking_minutes + x.support_minutes} minutes{x.operating_cost ? `, ${fmtMoney(x.operating_cost, x.currency)}` : ''}</span></div>{x.note ? <p className="mt-1">{x.note}</p> : null}<p className="mt-1 text-muted">{x.recorded_by_name}</p><DocRef doc={x.document} /></Row>)}
    </Section>
  );
}
