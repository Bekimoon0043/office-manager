import Link from 'next/link';
import type { Metadata } from 'next';
import { notFound } from 'next/navigation';
import { read } from '@/lib/core/queries';
import { fmtDate, fmtDateTime } from '@/lib/format';
import { stateLabel } from '@/lib/labels';
import type { Evidence, Standard } from '@/lib/reports';
import { Action, type FieldSpec } from '@/components/action';
import { ExportButton } from '@/components/reports/export-button';
import { OpenReview } from '@/components/reports/open-review';
import { EvidenceView } from '@/components/reports/shared';
import { Attention } from '@/components/decisions/attention';
import { isId } from '@/components/stock/shared';
import { Badge, Empty, Facts, NextStep, Notice, PageHeader, Row, RowLink, Section, Split, StateBadge } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Review' };
type Change = { ref: string; was: Record<string, unknown> | null; now: Record<string, unknown> | null };
type Review = {
  review: { id: string; ref: string; person_id: string; manager_id: string; person: string; manager: string; period_from: string; period_to: string; state: string; is_trial: boolean; shared_at: string | null; respond_by: string | null; opened_at: string | null; received_at: string | null; stance: string | null; response: string | null; responded_at: string | null; discussed_at: string | null; discussion: string | null; disagreement: string | null; finalized_at: string | null; recheck_at: string | null; recheck_reason: unknown };
  edition: { edition: number; content: Evidence; created_at: string }; changed_since: number; editions: Array<{ edition: number; at: string; reason: string | null; changes: Change[] }>; standard: Standard | null;
  challenges: Array<{ id: string; ref: string; subject: string; state: string; reviewer: string | null; due_at: string }>;
  conclusions: Array<{ no: number; edition: number; achieved: string; gaps: string; dependencies: string; support: string; next_objective: string; next_review_on: string; is_trial: boolean; decided_by_name: string; decided_at: string; commitments: Array<{ person: string; what: string; due_on: string }> }>;
  can: { manage: boolean; answer: boolean; challenge: boolean; export: boolean }; managers: Array<{ id: string; name: string }> | null;
};
const STANCE: Record<string, string> = { agree: 'Agrees', partly: 'Agrees partly', disagree: 'Does not agree' };
const area = (name: string, label: string, help?: string): FieldSpec => ({ name, label, type: 'textarea', required: true, help });
const text = (v: Record<string, unknown> | null) => v ? [stateLabel('result', String(v.class)).label, v.due_at ? `due ${fmtDateTime(String(v.due_at))}` : null, v.submitted_at ? `delivered ${fmtDateTime(String(v.submitted_at))}` : null, v.first_review ? stateLabel('result', String(v.first_review)).label.toLowerCase() : null].filter(Boolean).join(', ') : 'Not in the evidence';

export default async function ReviewPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const v = isId(id) ? await read<Review | null>('get_review', { p_id: id }) : null;
  if (!v) notFound();
  const r = v.review, base = { review_id: r.id }, open = v.challenges.filter((c) => c.state === 'open').length, people = [{ value: r.person_id, label: r.person }, { value: r.manager_id, label: r.manager }];
  const own = v.can.challenge || v.can.export;
  const step = r.recheck_at && v.can.manage ? 'Records changed after this review was finished. Reopen it or keep the conclusion'
    : r.state === 'prepared' ? 'Check the records, then share them' : r.state === 'finalized' ? null
    : v.changed_since && v.can.manage ? 'Records changed since this edition. Update the evidence' : open ? 'A challenge waits for an independent decision'
    : r.state === 'shared' ? (r.responded_at ? 'Discuss the evidence together' : 'The employee reads and answers') : 'Write the conclusion together';
  const mine = v.can.manage ? !(r.state === 'shared' && !r.responded_at) && !(open && !v.changed_since) : r.state === 'shared' && !r.responded_at;
  const conclude: FieldSpec[] = [area('achieved', 'What was achieved'), area('gaps', 'What was missing'), area('dependencies', 'What did not depend on the employee'), area('support', 'What the company provides'), area('next_objective', 'Next objective'), { name: 'next_review_on', label: 'Next review', type: 'date', required: true },
    { name: 'commitments', label: 'Commitments', type: 'rows', required: true, help: 'At least one of the employee and one of management.', columns: [{ name: 'person_id', label: 'Who', options: people }, { name: 'what', label: 'What' }, { name: 'due_on', label: 'By', type: 'date' }], defaultRows: people.map((p) => ({ person_id: p.value })) }];
  const stepCard = (
    <NextStep mine={mine} text={step} holder={mine ? null : r.state === 'shared' && !r.responded_at ? r.person : open ? v.challenges.find((c) => c.state === 'open')?.reviewer ?? 'management' : r.manager}>
      {v.can.manage ? <>
        {r.state === 'prepared' && !v.changed_since ? <Action label="Share with the employee" variant="primary" operation="review.share" base={base} confirm={`${r.person} sees every record and can answer and challenge.`} /> : null}
        {r.state !== 'finalized' && v.changed_since ? <Action label="Update the evidence" variant="primary" operation="review.refresh" base={base} fields={[{ name: 'reason', label: 'Reason', type: 'textarea' }]} /> : null}
        {['shared', 'discussed', 'reopened'].includes(r.state) ? <Action label="Record the discussion" variant={r.state === 'shared' && r.responded_at && !v.changed_since ? 'primary' : 'secondary'} operation="review.discuss" base={base} fields={[area('discussion', 'What was discussed'), { name: 'disagreement', label: 'Where you do not agree', type: 'textarea' }, { name: 'employee_present', label: 'The employee was present', type: 'checkbox', defaultValue: true }]} /> : null}
        {r.state === 'discussed' && !v.changed_since && !open ? <Action label="Write the conclusion" variant="primary" operation="review.finalize" base={base} submitLabel="Finish the review" fields={conclude} /> : null}
        {r.state === 'finalized' && r.recheck_at ? <><Action label="Reopen the review" variant="primary" operation="review.reopen" base={base} fields={[area('reason', 'Reason')]} /><Action label="Keep the conclusion" operation="review.keep" base={base} fields={[area('reason', 'Why the change does not matter')]} /></> : null}
      </> : null}
      {v.can.answer ? <Action label={r.responded_at ? 'Change my answer' : 'Answer'} variant={r.responded_at ? 'secondary' : 'primary'} operation="review.respond" base={base} description="Your answer stays in the review. If you do not agree, the review still continues, with your view in it." fields={[{ name: 'stance', label: 'Do the records describe your work correctly?', type: 'select', required: true, options: [{ value: 'agree', label: 'Yes' }, { value: 'partly', label: 'Partly' }, { value: 'disagree', label: 'No' }] }, area('response', 'Your view')]} /> : null}
    </NextStep>
  );
  return (
    <>
      {own && r.shared_at && !r.opened_at ? <OpenReview id={r.id} /> : null}
      <div>
        <PageHeader kicker={`${r.ref} · ${fmtDate(r.period_from)} to ${fmtDate(r.period_to)}`} title={own ? 'My review' : `Review of ${r.person}`} back={{ href: '/results', label: 'My results' }} state={<><StateBadge kind="review" state={r.state} />{r.is_trial ? <Badge tone="info">Trial</Badge> : null}</>} actions={<>{v.can.export ? <ExportButton base={{ kind: 'evidence', id: r.id }} /> : null}</>} />
        {step ? (
          <Attention on={mine}>{stepCard}</Attention>
        ) : null}
        {v.can.manage && r.state === 'finalized' && !r.recheck_at ? <p><Action label="Reopen the review" operation="review.reopen" base={base} fields={[area('reason', 'Reason')]} /></p> : null}
      </div>

      <Split side={
        <>
      <Section title="Expected results">{v.standard ? <Facts items={[['Role', v.standard.role_label], ['Expected', v.standard.expectations], ['Proof', v.standard.evidence], ['Considered', v.standard.context], ['Agreed', `${fmtDateTime(v.standard.set_at)} by ${v.standard.set_by_name}${v.standard.set_late ? ', after the period began' : ''}`], ['Confirmed', v.standard.accepted_at ? fmtDateTime(v.standard.accepted_at) : 'Not confirmed by the employee']]} /> : <Empty>No expected results were agreed for this period. The conclusion must take this into account.</Empty>}</Section>
      <Section title="Dates"><Facts items={[['Manager', r.manager], ['Shared', r.shared_at ? fmtDateTime(r.shared_at) : 'Not yet'], ['Answer until', r.respond_by ? fmtDateTime(r.respond_by) : null], ['Opened by the employee', r.opened_at ? fmtDateTime(r.opened_at) : null], ['Finished', r.finalized_at ? fmtDateTime(r.finalized_at) : null]]} />
        {v.can.manage && v.managers?.length && r.state !== 'finalized' ? <p className="px-4 py-3"><Action label="Hand over to another manager" operation="review.set_manager" base={base} fields={[{ name: 'manager_id', label: 'Manager', type: 'select', required: true, options: v.managers.map((m) => ({ value: m.id, label: m.name })) }, area('reason', 'Reason')]} /></p> : null}
        <p className="px-4 py-3 text-sm text-muted">Only the employee, the manager and, for one disputed record, its independent reviewer can read this. <Link className="font-semibold text-brand underline-offset-4 hover:underline" href="/results">Back to my results</Link></p></Section>
        </>
      }>
      {v.conclusions.map((c, i) => (
        <Section key={c.no} title={i === 0 && r.state === 'finalized' ? 'Conclusion' : `Earlier conclusion ${c.no}`}>
          <Facts items={[['Achieved', c.achieved], ['Missing', c.gaps], ['Outside the influence of the employee', c.dependencies], ['Support by the company', c.support], ['Next objective', c.next_objective], ['Next review', fmtDate(c.next_review_on)], ['Decided', `${fmtDateTime(c.decided_at)} by ${c.decided_by_name}, on edition ${c.edition}`]]} />
          {c.commitments.map((x, j) => <Row key={j}><span className="font-semibold">{x.person}</span>: {x.what} <span className="num text-muted">by {fmtDate(x.due_on)}</span></Row>)}
        </Section>
      ))}
      {r.response || r.discussion ? <Section title="Both views"><Facts items={[r.response ? [`${r.person}, ${fmtDateTime(r.responded_at)}`, `${STANCE[r.stance ?? ''] ?? ''}. ${r.response}`] : null, r.discussion ? [`Discussion, ${fmtDateTime(r.discussed_at)}`, r.discussion] : null, ['Not agreed', r.disagreement]]} /></Section> : null}
      {v.can.manage || v.challenges.length || v.can.challenge ? (
        <Section title="Challenges" count={v.challenges.length} action={v.can.challenge ? <Action label="Challenge something else" size="sm" operation="review.challenge" base={base} description="A person outside this review decides. For one work record, use the button on that record." fields={[{ name: 'subject', label: 'What is wrong', required: true }, area('explanation', 'What is right and how it can be checked')]} /> : undefined}>
          {v.challenges.length ? v.challenges.map((c) => <RowLink key={c.id} href={`/results/challenges/${c.id}`} refText={c.ref} title={c.subject} meta={<span>{c.reviewer ? `Decided by ${c.reviewer}` : 'Nobody is named yet'}</span>} right={<StateBadge kind="challenge" state={c.state} />} />) : <Empty>Nothing was challenged.</Empty>}
        </Section>
      ) : null}
      {v.changed_since ? <div><Notice tone="warn" title="Newer records exist">{v.changed_since} {v.changed_since === 1 ? 'record' : 'records'} changed since edition {v.edition.edition}. The manager updates the evidence before any conclusion.</Notice></div> : null}
      <p className="num text-sm text-muted">Evidence, edition {v.edition.edition}, collected {fmtDateTime(v.edition.created_at)}</p>
      <EvidenceView e={v.edition.content} act={v.can.challenge ? (row) => <Action label="Challenge this record" size="sm" operation="review.challenge" base={{ ...base, task_id: row.task_id }} description="A person outside this review compares the record with your account." fields={[area('explanation', 'What is wrong and what proves it'), { name: 'document_file', label: 'Proof', type: 'files', register: { target: 'document_id', fixedClass: 'FILE.C06', single: true } }]} /> : undefined} />
      {v.editions.length > 1 ? <Section title="Editions of the evidence" count={v.editions.length}>{v.editions.map((e) => <Row key={e.edition}><p><span className="font-semibold">Edition {e.edition}</span> <span className="num text-muted">{fmtDateTime(e.at)}</span> {e.reason}</p>{e.changes.map((c, i) => <p key={i} className="mt-1"><span className="num text-muted">{c.ref}</span> {text(c.was)} &rarr; <span className="font-semibold">{text(c.now)}</span></p>)}</Row>)}</Section> : null}
      </Split>
    </>
  );
}
