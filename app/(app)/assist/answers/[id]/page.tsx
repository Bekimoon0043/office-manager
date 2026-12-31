import { notFound } from 'next/navigation';
import { fmtDateTime } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { projectOptions } from '@/lib/data';
import { choose } from '@/lib/stock';
import { TOPICS, type Answer } from '@/lib/assist';
import { Action } from '@/components/action';
import { ClaimRow } from '@/components/assist/shared';
import { note, pick } from '@/components/engineering/shared';
import { isId } from '@/components/stock/shared';
import { Notice, PageHeader, Section } from '@/components/ui/display';

export const metadata = { title: 'Answer' };

export default async function AnswerPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const a = isId(id) ? await read<Answer | null>('get_answer', { p_id: id }) : null;
  if (!a) notFound();
  const options = a.options ?? [], field = options[0]?.field, asked = { question: a.question, ...(a.topic ? { topic: a.topic } : {}), ...(a.project ? { project_id: a.project.id } : {}), ...(a.asked?.item_id ? { item_id: a.asked.item_id } : {}), ...(a.asked?.quantity ? { quantity: a.asked.quantity } : {}) };
  return (
    <>
      <div><PageHeader back={{ href: '/assist?view=ask', label: 'Your questions' }} kicker={a.project ? `${a.project.ref} ${a.project.name}` : a.topic === 'next' ? 'Your own work' : 'The records you can open'} title={a.question}><p className="num mt-1 text-sm text-muted">As of {fmtDateTime(a.as_of)}</p></PageHeader></div>
      {a.state === 'closed' ? <Notice tone="warn" title="This answer is closed">Your access to its records has changed. Ask again.</Notice> : a.state === 'withdrawn' ? <Notice tone="warn" title="Reported as wrong">Do not use this answer. Ask again or ask the owner of the work.</Notice> : null}
      {a.claims.length ? <Section title="Answer" className="mb-5">{a.claims.map((c, i) => <ClaimRow key={i} c={c} choose={a.state === 'choose'} />)}</Section> : null}
      <div className="flex flex-wrap gap-2">
        {options.length && field ? <Action label={field === 'project_id' ? 'Choose the project' : 'Choose the item'} variant="primary" operation="assist.ask" base={asked} redirectTo="/assist/answers/{answer_id}" fields={[pick(field, field === 'project_id' ? 'Project' : 'Item', options.map((o) => ({ value: o.id, label: o.label })), { required: true })]} /> : null}
        <Action label="Ask again" operation="assist.ask" redirectTo="/assist/answers/{answer_id}" fields={[note('Question', true, 'question', undefined), pick('project_id', 'Project', await projectOptions(), { defaultValue: a.project?.id ?? '' }), pick('topic', 'Subject', choose(TOPICS), { help: 'Leave it empty to let the words decide.' })]} />
        {['answered', 'unknown'].includes(a.state) ? <Action label="This is wrong" operation="assist.wrong" base={{ answer_id: a.id }} fields={[note('What is wrong', true, 'reason', 'Do not copy figures or names. The owner of the service reads this.')]} /> : null}
      </div>
    </>
  );
}
