import { notFound } from 'next/navigation';
import { fmtDateTime } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { filingClassOptions, projectOptions, projectStageScope } from '@/lib/data';
import { CHANNELS, type Intake } from '@/lib/assist';
import { Action } from '@/components/action';
import { FileView } from '@/components/assist/file-view';
import { History } from '@/components/decision';
import { DocRef, note, pick, text } from '@/components/engineering/shared';
import { day, isId } from '@/components/stock/shared';
import { Badge, Facts, Notice, PageHeader, Row, Section, Split, StateBadge } from '@/components/ui/display';
import { StepPanel } from '@/components/buying/steps';

export const metadata = { title: 'Received file' };

export default async function IntakePage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = isId(id) ? await read<Intake | null>('get_intake', { p_id: id }) : null;
  if (!d) notFound();
  const { intake: i, hints: h, can } = d, open = ['review', 'returned'].includes(i.state);
  const [projects, active, proposal, company] = can.settle || can.answer ? await Promise.all([can.settle ? d.places : projectOptions(), filingClassOptions('active'), filingClassOptions('proposal'), filingClassOptions('company')]) : [[], [], [], []];
  // one possible project and no conflict: it is filled in, and the person confirms it with the form
  const place = i.project_id ?? (h && h.projects.length === 1 ? h.projects[0].id : ''), code = i.kind_code ?? h?.kind ?? '', kind = d.kinds.find((k) => k.code === code);
  const stage = projects.find((p) => p.value === place)?.stage, cls = kind ? (place ? (projectStageScope(stage) === 'proposal' ? kind.proposal : kind.active) : kind.company) : '';
  const classes = [...active.map((c) => ({ ...c, label: `Project: ${c.label}` })), ...proposal.map((c) => ({ ...c, label: `Offer stage: ${c.label}` })), ...company.map((c) => ({ ...c, label: `Company: ${c.label}` }))];
  const doubt = Boolean(h && (h.conflict || h.projects.length > 1 || h.same.length || h.same_hidden)), first = d.files[0]?.name.replace(/\.[a-z0-9]+$/i, '') ?? '';
  const known = h ? [...h.same, ...h.older] : [];
  return (
    <>
      <div><PageHeader back={{ href: '/assist', label: 'Assistance' }} kicker={<><span className="num">{i.ref}</span> · Received file</>} title={d.files[0] ? `${d.files[0].name}${d.files.length > 1 ? ` and ${d.files.length - 1} more` : ''}` : i.ref} state={<><StateBadge kind="ai_intake" state={i.state} />{i.sensitive ? <Badge tone="gold">Confidential</Badge> : null}</>} /></div>
      <StepPanel idle={!open} mine={can.settle || can.answer} holder={open && !can.settle && !can.answer ? (i.state === 'returned' ? i.submitted_by : i.owner) : null}
        text={i.state === 'returned' ? (can.answer ? 'Answer the question.' : 'The sender answers a question.') : i.state === 'review' ? (can.settle ? (h?.same.length ? 'An identical file is on record. Link it, or say why a second record is needed.' : 'Look at the file and choose its place.') : 'Document control chooses its place.') : i.state === 'filed' ? 'The file is on record. This is not an approval.' : i.state === 'same' ? 'The same file was already on record.' : 'The file was not kept as a record.'}>
        {can.answer ? <Action label="Answer" variant="primary" operation="assist.answer_file" base={{ intake_id: i.id }} fields={[note('Answer', true, 'text'), pick('project_id', 'Project', projects), { name: 'file_ids', label: 'Better copy or missing page', type: 'files' }]} /> : null}
        {can.settle && h?.same.length ? <Action label="It is the same record" variant="primary" operation="assist.same" base={{ intake_id: i.id }} fields={[pick('document_id', 'Record', h.same.map((x) => ({ value: x.id, label: `${x.ref} ${x.title}` })), { required: true, defaultValue: h.same[0].id })]} /> : null}
        {can.settle ? <Action label="File as a new record" variant="primary" operation="assist.file" base={{ intake_id: i.id }} redirectTo="/documents/{document_id}" fields={[
          text('title', 'Title', first, { required: true }), pick('project_id', 'Project', projects, { defaultValue: place, help: 'Leave it empty for a company record.' }), pick('filing_class', 'Filed as', classes, { required: true, defaultValue: cls ?? '' }), text('originating_party', 'Sender', i.sender), text('external_ref', 'Their number'), pick('kind_code', 'Read its details as', d.kinds.map((k) => ({ value: k.code, label: k.label })), { defaultValue: code, help: 'A person then checks each detail. Leave it empty to file only.' }),
          note(doubt ? 'Why this place is right' : 'Reason, when the place differs from what the sender said', doubt, 'reason'),
        ]} /> : null}
        {can.settle && h?.older.length ? <Action label="File as a new version" operation="assist.file" base={{ intake_id: i.id }} redirectTo="/documents/{document_id}" description="The earlier version stays on record." fields={[pick('document_id', 'Record', h.older.map((x) => ({ value: x.id, label: `${x.ref} ${x.title}` })), { required: true, defaultValue: h.older[0].id }), text('change_reason', 'What changed', '', { required: true }), text('source_revision', 'Version printed on it'), note('Reason, when the project differs', false, 'reason')]} /> : null}
        {can.settle && i.state === 'review' ? <Action label="Ask the sender" operation="assist.ask_sender" base={{ intake_id: i.id }} fields={[note('Question', true, 'question'), day('due_on', 'Answer needed by', '', { required: true })]} /> : null}
        {can.discard ? <Action label="Do not keep it" operation="assist.discard" base={{ intake_id: i.id }} description="The receipt and the file stay in the history. No record is made." fields={[note('Reason', true, 'reason')]} /> : null}
      </StepPanel>
      {i.question ? <Notice tone="warn" title="Question to the sender">{i.question}</Notice> : null}
      {h && open ? <>
        {h.conflict ? <Notice tone="warn" title="The project does not fit">The sender chose {i.project ?? 'no project'}, but the names in the file point to {h.projects.map((p) => p.label).join(' and ') || 'another project'}.</Notice> : h.projects.length > 1 ? <Notice tone="warn" title="More than one project is possible">{h.projects.map((p) => p.label).join(', ')}. Read the file before you choose.</Notice> : null}
        {h.same_hidden ? <Notice tone="warn" title="An identical file is on record">You cannot open that record. Ask management before you make a second one.</Notice> : null}
        {h.twice.length ? <Notice tone="info" title="The same file waits twice">See also {h.twice.map((x) => x.ref).join(', ')}.</Notice> : null}
      </> : null}
      <Split side={<>
        <Section title="Details"><Facts items={[['Sent by', i.submitted_by], ['Received', <span key="r" className="num">{fmtDateTime(i.received_at)}</span>], ['How it came', CHANNELS[i.channel] ?? i.channel], ['Sender', i.sender], ['Project', i.project], ['Said to be', i.kind], ['Note', i.note], ['Record', d.result ? <DocRef key="d" doc={d.result} /> : null], ['Settled by', i.settled_by ? `${i.settled_by}, ${fmtDateTime(i.settled_at)}` : null], ['Reason', i.settle_note]]} /></Section>
        <Section title="History"><History events={d.history} /></Section>
      </>}>
        <Section title="File"><FileView files={d.files} /></Section>
        {known.length ? <Section title="Compare with" count={known.length}>{known.map((x) => <Row key={x.id}><DocRef doc={x} files /></Row>)}</Section> : null}
      </Split>
    </>
  );
}
