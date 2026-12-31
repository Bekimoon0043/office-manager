import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDateTime } from '@/lib/format';
import { getMe } from '@/lib/session';
import { read } from '@/lib/core/queries';
import { FAULTS, type Reading } from '@/lib/assist';
import { subjectHref } from '@/lib/labels';
import { Action } from '@/components/action';
import { ReadingDesk } from '@/components/assist/reading-desk';
import { check, person } from '@/components/contracts/shared';
import { DocRef, LINK, note, pick } from '@/components/engineering/shared';
import { day, isId, number } from '@/components/stock/shared';
import { Button } from '@/components/ui/button';
import { Badge, Facts, Notice, PageHeader, Row, Section, Split, StateBadge } from '@/components/ui/display';
import { StepPanel } from '@/components/buying/steps';

export const metadata = { title: 'Details of a document' };
const TONE = { ok: 'ok', note: 'neutral', differs: 'warn', stop: 'danger' } as const, WORD = { ok: 'Fits', note: 'Note', differs: 'Differs', stop: 'Stops' } as const;
const DONE: Record<string, string> = { prepared: 'prepared the details', to_person: 'passed it to a person', accepted: 'accepted', corrected: 'corrected', entered: 'entered', unreadable: 'marked as not readable', conflict: 'sent a later value that was not used', line_added: 'added a line', line_dropped: 'removed a line', finished: 'finished the check', returned: 'returned it', answered: 'answered', passed: 'passed it on', retry: 'asked the service again', recheck: 'asked for a new check', confirmed: 'confirmed it again', found_wrong: 'found it wrong', replaced: 'replaced it with a newer version' };

export default async function ReadingPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const [me, d] = await Promise.all([getMe(), isId(id) ? read<Reading | null>('get_reading', { p_id: id }) : null]);
  if (!d) notFound();
  const { job: j, can } = d, base = { job_id: j.id };
  const rows = [...new Set(d.fields.filter((f) => f.row > 0).map((f) => f.row))];
  const used = new Set(d.fields.filter((f) => f.row > 0 && f.final !== null).map((f) => f.row));
  const left = d.fields.filter((f) => f.state === 'open' && (f.proposed || f.doubt || (f.required && (f.row === 0 || used.has(f.row) || (!used.size && f.row === 1))))).length;
  const differs = d.checks.some((c) => c.state === 'differs'), stops = d.checks.find((c) => c.state === 'stop'), mine = can.review || can.answer || can.close || can.recheck;
  const step = j.state === 'received' ? 'The details are being prepared. You can also fill them in by hand.' : j.state === 'review' ? (!can.review ? 'The details are being checked.' : stops ? 'Return the document. It cannot be used like this.' : left ? `Compare with the document and settle ${left} ${left === 1 ? 'detail' : 'details'}.` : 'All details are settled. Finish the check.')
    : j.state === 'returned' ? (can.answer ? 'Correct the document, then say that it is corrected.' : 'The document is being corrected.') : j.state === 'verified' ? `${d.next.step}.` : j.state === 'applied' ? (j.recheck ? 'Check it again. Its preparation was faulty.' : 'The details were used. Nothing is open here.') : 'A newer version replaced this one.';
  const receipt = j.receipt ? subjectHref(j.receipt.type, j.receipt.id) : null;
  return (
    <>
      <div data-wide><PageHeader back={{ href: '/assist', label: 'Assistance' }} kicker={<><span className="num">{j.ref}</span> · {j.kind_label}</>} title={d.document.title ?? j.ref} state={<><StateBadge kind="ai_job" state={j.state} />{j.kind === 'notice' && ['received', 'review'].includes(j.state) ? <Badge tone="danger">Read today</Badge> : null}</>} /></div>
      <StepPanel text={step} mine={mine} idle={j.state === 'superseded' || (j.state === 'applied' && !j.recheck)} to={can.review && j.state === 'review' && !stops && left > 0 && { href: '#details', label: 'Go to the details' }} holder={mine || ['applied', 'superseded'].includes(j.state) ? null : j.state === 'returned' ? j.return_to : j.owner ?? 'nobody yet'}>
        {can.review && !stops ? <Action label="Finish the check" variant="primary" operation="assist.finish" base={{ ...base, version: j.version }} disabledReason={left ? `${left} ${left === 1 ? 'detail is' : 'details are'} not settled yet.` : null} confirm={differs ? undefined : 'The details become fixed. The next step uses them.'} fields={differs ? [note('What you found and what happens next', true)] : undefined} /> : null}
        {can.close ? <Button asChild variant="primary"><Link href={d.next.path}>Go to the next step</Link></Button> : null}
        {can.close ? <Action label="Close without a next step" operation="assist.close" base={base} fields={[note('What was done with it', true)]} /> : null}
        {can.recheck ? <Action label="Record the new check" variant="primary" operation="assist.rechecked" base={base} fields={[check('correct', 'The record made from it is correct'), note('What you compared', true)]} /> : null}
        {can.answer ? <Action label="It is corrected" variant={can.review ? 'secondary' : 'primary'} operation="assist.resume" base={base} description="File a corrected paper as a new version of the record first. The check then starts again with it." fields={[note('What was corrected', true, 'text')]} /> : null}
        {can.manual ? <Action label="Fill in by hand" operation="assist.manual" base={base} confirm="The service stops with this document. You fill in the details yourself." /> : null}
        {can.retry ? <Action label="Let the service read it" operation="assist.retry" base={base} confirm="The document goes to the approved language model. A person still checks each detail." /> : null}
        {can.return ? <Action label="Return for correction" variant={stops ? 'primary' : 'secondary'} operation="assist.return" base={base} fields={[person('person_id', 'Who corrects it'), note('What is wrong, exactly', true, 'problem'), day('due_on', 'Needed by', '', { required: true })]} /> : null}
        {can.pass ? <Action label="Give to somebody else" operation="assist.pass" base={base} fields={[person('person_id', 'New person', '', { excludePersonIds: j.owner_id ? [j.owner_id] : [me.person.id] }), note('Reason', true, 'reason')]} /> : null}
      </StepPanel>
      {j.return_note && j.state === 'returned' ? <Notice tone="warn" title="Returned">{j.return_note}</Notice> : null}
      {j.error && j.state === 'review' ? <Notice tone="info" title="Filled in by a person">{FAULTS[j.error] ?? j.error}.</Notice> : null}
      {d.checks.length ? <Section title="What does not fit, and what to know" className="mb-5">{d.checks.map((c, i) => <Row key={i} className="flex gap-3"><span className="w-16 shrink-0"><Badge tone={TONE[c.state]}>{WORD[c.state]}</Badge></span><p>{c.text}</p></Row>)}</Section> : null}
      <ReadingDesk jobId={j.id} files={d.files} fields={d.fields} canEdit={can.review} />
      {can.review && d.has_lines ? <div className="mb-5 flex flex-wrap gap-2"><Action label="Add a line" operation="assist.line" base={base} />{rows.length > 1 ? <Action label="Remove a line" operation="assist.line" base={base} fields={[pick('drop', 'Line', rows.map((r) => ({ value: String(r), label: `Line ${r}` })), { required: true }), note('Reason', true, 'reason')]} /> : null}</div> : null}
      <Split side={<>
        <Section title="About this check"><Facts items={[['Document', <DocRef key="d" doc={d.document} />], !d.document.current ? ['Version', <Badge key="v" tone="warn">A newer version exists</Badge>] : null, ['With', j.owner], ['Due', j.due_at && ['received', 'review', 'returned', 'verified'].includes(j.state) ? <span key="u" className="num">{fmtDateTime(j.due_at)}</span> : null], ['Prepared by', j.made_with.model ? `${j.made_with.model}, instruction ${j.made_with.version}` : 'A person'], ['Checked by', j.verified_by ? `${j.verified_by}, ${fmtDateTime(j.verified_at)}` : null], ['Finding', j.finish_note], ['Used in', j.receipt ? receipt ? <Link key="x" className={LINK} href={receipt}>Open the record</Link> : j.receipt.note ?? 'A record of another person' : null]]} /></Section>
        {can.time ? <div><Action label="Record the time" operation="assist.sample" base={base} description="Minutes for this one document. The figures show if the service saves time." fields={[number('by_hand', 'By hand it would take'), number('preparing', 'Preparing'), number('reviewing', 'Checking'), number('correcting', 'Correcting'), number('missed', 'Problems it missed', 0), number('unsupported', 'Statements without a source', 0)]} /></div> : null}
      </>}>
        {d.reply ? <Section title="Draft of a neutral confirmation" action={<Link className={`${LINK} tap inline-flex min-h-11 items-center text-sm`} href="/office?view=letters">Write a letter</Link>}><p className="px-4 py-3 text-sm">{d.reply}</p></Section> : null}
        <Section title="What was done" count={d.reviews.length}>{d.reviews.map((r, i) => <Row key={i}><p><span className="font-semibold">{r.by}</span> {DONE[r.action] ?? r.action.replace(/_/g, ' ')}{r.field ? `: ${r.field}` : ''}{r.new ? <> <q>{r.new}</q></> : null}{r.old && r.old !== r.new ? <span className="text-muted">, before: <q>{r.old}</q></span> : null}{r.reason ? <span className="block text-muted">{FAULTS[r.reason] ?? r.reason}</span> : null}<span className="num block text-xs text-muted">{fmtDateTime(r.at)}</span></p></Row>)}</Section>
      </Split>
    </>
  );
}
