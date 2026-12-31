import type { Metadata } from 'next';
import Link from 'next/link';
import { fmtDateTime } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { projectOptions } from '@/lib/data';
import { choose } from '@/lib/stock';
import { CHANNELS, TOPICS, type AssistHome, type Row } from '@/lib/assist';
import { Action } from '@/components/action';
import { DeskRow } from '@/components/assist/shared';
import { check } from '@/components/contracts/shared';
import { note, pick, text } from '@/components/engineering/shared';
import { Button } from '@/components/ui/button';
import { Badge, Empty, FilterChips, Notice, PageHeader, RowLink, Section, Tabs } from '@/components/ui/display';
import { Yours } from '@/components/buying/yours';
import { SettledList } from '@/components/motion/settled-list';

export const metadata: Metadata = { title: 'Assistance' };
const VIEWS = [['check', 'To check'], ['send', 'Send a file'], ['ask', 'Ask']] as const;

export default async function AssistPage({ searchParams }: { searchParams: Promise<{ view?: string; show?: string }> }) {
  const sp = await searchParams, view = VIEWS.find(([k]) => k === sp.view)?.[0] ?? 'check';
  const [h, projects] = await Promise.all([read<AssistHome>('assist_home'), projectOptions()]);
  const answers = view === 'ask' ? await read<Array<{ id: string; question: string; at: string; state: string }>>('my_answers') : [];
  const FILTERS: Array<[string, string, (x: Row) => boolean]> = [['files', 'Received files', (x) => x.type === 'ai_intake'], ['details', 'Details to check', (x) => x.type === 'ai_job' && ['received', 'review', 'returned'].includes(x.state)], ['next', 'Waiting for the next step', (x) => x.state === 'verified'], ['late', 'Late', (x) => Boolean(x.late)]];
  const f = FILTERS.find(([k]) => k === sp.show), rows = f ? h.rows.filter(f[2]) : h.rows, mine = rows.filter((x) => x.mine), others = rows.filter((x) => !x.mine);
  const here = { check: ['AI01', 'AI02', 'AI04', 'AI05', 'AI06', 'AI07', 'AI08', 'AI09'], send: ['AI01'], ask: ['AI10'] }[view], paused = h.paused.filter((p) => here.includes(p.code));
  return (
    <>
      <div><PageHeader title="Assistance" actions={h.can.run ? <Button asChild variant="secondary"><Link href="/assist/service">Services</Link></Button> : null} /></div>
      <Tabs current={view} tabs={VIEWS.map(([key, label]) => ({ key, label, href: key === 'check' ? '/assist' : `/assist?view=${key}`, count: key === 'check' ? h.rows.filter((x) => x.mine).length : undefined }))} />
      {paused.map((p) => <Notice key={p.code} tone="warn" title={`Paused: ${p.name}`}>{p.manual}</Notice>)}
      {view === 'check' ? <>
        <Yours types={['ai_']} rest={false} />
        <FilterChips label="Show" current={f?.[0] ?? null} options={[{ key: null, label: 'All', href: '/assist' }, ...FILTERS.map(([k, l, test]) => ({ key: k, label: `${l} (${h.rows.filter(test).length})`, href: `/assist?show=${k}` }))]} />
        <Section title="Waits for you" count={mine.length} className="mb-5">{mine.length ? <SettledList>{mine.map((x) => <DeskRow key={x.id} x={x} />)}</SettledList> : <Empty>Nothing waits for your check.</Empty>}</Section>
        {others.length ? <Section title="With others" count={others.length} className="mb-5">{others.map((x) => <DeskRow key={x.id} x={x} />)}</Section> : null}
        {!f && h.done.length ? <Section title="Used lately" count={h.done.length} className="mb-5">{h.done.map((x) => <DeskRow key={x.id} x={x} />)}</Section> : null}
      </> : view === 'send' ? <>
        <div className="mb-5"><Action label="Send a file" variant="primary" operation="assist.send" redirectTo="/assist/files/{intake_id}" description="You get a receipt number at once. Document control then puts the file in its place. Being received does not mean approved." fields={[
          { name: 'file_ids', label: 'File', type: 'files', required: true, help: 'Pages of one paper go together. Send different papers one by one.' }, pick('channel', 'How it reached you', choose(CHANNELS), { required: true }), text('sender', 'Who sent it'), pick('project_id', 'Project, if you know it', projects), pick('kind_code', 'What it is, if you know it', h.kinds.map((k) => ({ value: k.code, label: k.label }))), note('Note', false), check('sensitive', 'Personal or confidential. Only management opens it'),
        ]} /></div>
        <Section title="Files you sent" count={h.sent.length} className="mb-5">{h.sent.length ? h.sent.map((x) => <DeskRow key={x.id} x={x} />) : <Empty>You have not sent a file yet.</Empty>}</Section>
      </> : <>
        <div className="mb-5">
          <Action label="Ask a question" variant="primary" operation="assist.ask" redirectTo="/assist/answers/{answer_id}" disabledReason={paused.length ? 'Answers are paused.' : null} description="The answer comes from the records you may open. It changes nothing." fields={[note('Question', true, 'question', 'For example: Are 8 jet nozzles free?'), pick('project_id', 'Project', projects), pick('topic', 'Subject', choose(TOPICS), { help: 'Leave it empty to let the words decide.' })]} />
        </div>
        <Section title="Your questions" count={answers.length} className="mb-5">{answers.length ? answers.map((a) => <RowLink key={a.id} href={`/assist/answers/${a.id}`} title={a.question} meta={<span className="num">{fmtDateTime(a.at)}</span>} right={a.state === 'answered' ? null : <Badge tone={a.state === 'choose' ? 'warn' : 'neutral'}>{{ choose: 'Choose first', unknown: 'Not known', withdrawn: 'Reported as wrong' }[a.state] ?? a.state}</Badge>} />) : <Empty>You have not asked anything yet.</Empty>}</Section>
      </>}
    </>
  );
}
