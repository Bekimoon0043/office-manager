import type { Metadata } from 'next';
import { notFound } from 'next/navigation';
import { fmtDateTime } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { OUTCOME, type ItemPage } from '@/lib/rollout';
import { Action } from '@/components/action';
import { person } from '@/components/contracts/shared';
import { History } from '@/components/decision';
import { DocRef, note } from '@/components/engineering/shared';
import { isId } from '@/components/stock/shared';
import { AttemptButton, CheckItem, DefectRow, LoadRow, defectFields } from '@/components/rollout/parts';
import { Badge, Empty, Facts, NextStep, PageHeader, Section, Split, StateBadge } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Release check' };

export default async function ReleaseItemPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params, d = isId(id) ? await read<ItemPage | null>('get_release_item', { p_id: id }) : null;
  if (!d) notFound();
  const { release: r, item: i, runs, can } = d, test = ['test', 'exercise'].includes(i.kind), base = { release_id: r.id }, mine = runs.find((x) => x.can_review), last = runs[0];
  const view = { batch: 'records', test: 'tests', exercise: 'tests', policy: 'scope', cutover: 'switch', follow: 'switch', gate: 'overview' }[i.kind];
  return (
    <>
      <PageHeader back={{ href: `/rollout/${r.id}?view=${view}`, label: r.title }} kicker={<><span className="num">{i.code}</span> · {i.kind === 'exercise' ? 'Exercise with employees' : test ? 'Technical test' : 'Release check'}</>} title={i.title} state={<StateBadge kind="ro_check" state={i.included ? i.state : 'out'} />} />
      {test ? <NextStep mine={Boolean(mine) || (can.attempt && !['passed', 'review'].includes(i.state))} idle={i.state === 'passed' || !i.included} holder={i.state === 'review' ? last?.reviewer : i.owner}
        text={!i.included ? 'This is outside the release.' : mine ? `Review attempt ${mine.attempt}.` : i.state === 'passed' ? 'Passed on this revision.' : i.state === 'review' ? 'The latest result waits for its review.' : i.state === 'old' ? 'The release changed after the last attempt. Run it again, or say why the result still holds.' : i.state === 'fail' ? 'Repair the cause, then run it again.' : 'Run it and record what happened.'}>
        {can.attempt && !mine && i.state !== 'passed' ? <AttemptButton item={i} release={r.id} /> : null}
        {can.attempt && i.state === 'old' && last?.outcome === 'pass' && last.review === 'accepted' ? <Action label="The earlier result still holds" operation="rollout.carry" base={{ ...base, run_id: last.id }} description="Another person reviews your reason." fields={[note('Why the change does not touch this test', true, 'reason'), person('reviewer_id', 'Who reviews it', '', { help: 'Not yourself.' })]} /> : null}
      </NextStep> : null}
      <Split sideLabel="About this check" side={<>
        <Section title="What must be proven"><Facts items={[['Do', i.detail], ['Expected', i.expect], ['Owner', i.owner], ['Software', <span key="b" className="num">{r.build}</span>], ['Revision', r.revision]]} /></Section>
        {d.history.length ? <Section title="History"><History events={d.history} /></Section> : null}
      </>}>
        {!test || Object.entries(i.can).some(([k, v]) => v && k !== 'done') || !i.included ? <Section title="Status"><CheckItem i={i} release={r.id} /></Section> : null}
        {test ? <Section title="Attempts" count={runs.length}>{runs.length ? runs.map((x) => <div key={x.id} className="border-b border-rule">
          <div className="flex flex-wrap items-center justify-between gap-3 px-4 pt-3 sm:px-5"><h3 className="text-base font-semibold">Attempt {x.attempt}</h3><span className="flex flex-wrap gap-2"><Badge tone={x.outcome === 'pass' ? 'ok' : 'danger'}>{OUTCOME[x.outcome]}</Badge>{x.review !== 'accepted' ? <Badge tone={x.review === 'open' ? 'warn' : 'danger'}>{x.review === 'open' ? 'Waiting for its review' : 'Returned'}</Badge> : null}{x.revision !== r.revision ? <Badge>Revision {x.revision}</Badge> : null}{x.carried ? <Badge tone="info">Earlier result used again</Badge> : null}</span></div>
          <Facts items={[['Signed in as', x.role], ['Start', x.start], ['Done', x.action], ['Result', x.actual], ['Refused because', x.refusal], ['Proof', <span key="p">{x.evidence} <DocRef doc={x.document} /></span>], ['Tested by', <span key="t">{x.tester}, <span className="num">{fmtDateTime(x.at)}, {x.build}</span></span>], ['Review', x.review === 'open' ? `With ${x.reviewer}` : <span key="r">{x.reviewer}, <span className="num">{fmtDateTime(x.reviewed_at)}</span>{x.note ? `: ${x.note}` : ''}</span>]]} />
          {x.can_review || (can.defect && x.outcome !== 'pass') ? <div className="flex flex-wrap gap-2 px-4 pb-3 sm:px-5">{x.can_review ? <><Action label="Accept the result" size="sm" variant="primary" operation="rollout.review" base={{ ...base, run_id: x.id, accept: true }} description="You looked at the proof. A failed attempt stays a failed attempt." fields={[note('Note', false)]} /><Action label="Send back" size="sm" operation="rollout.review" base={{ ...base, run_id: x.id, accept: false }} fields={[note('What is missing')]} /></> : null}{can.defect && x.outcome !== 'pass' ? <Action label="Report the problem" size="sm" operation="rollout.defect" base={{ ...base, run_id: x.id }} fields={defectFields()} /> : null}</div> : null}
          {x.defects.map((f) => <DefectRow key={f.id} d={f} />)}
        </div>) : <Empty>No attempt yet.</Empty>}</Section> : null}
        {i.kind === 'batch' ? <Section title="Imports" count={d.loads.length}>{d.loads.length ? d.loads.map((l) => <LoadRow key={l.id} l={l} />) : <Empty>No records were brought in yet.</Empty>}</Section> : null}
      </Split>
    </>
  );
}
