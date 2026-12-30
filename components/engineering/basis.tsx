import { fmtDate } from '@/lib/format';
import type { ProjectChoices } from '@/lib/data';
import { DISPOSITIONS, opts, SOURCE_KINDS, type DesignInput, type EngineeringFile, type Requirement, type Rfi } from '@/lib/engineering';
import { Action, type FieldSpec } from '@/components/action';
import { Badge, Empty, Row, Section, StateBadge } from '@/components/ui/display';
import { DocRef, Impacts, note, packageField, packageOptions, pick, text, upload } from './shared';

export function BasisView({ e, choices }: { e: EngineeringFile; choices: ProjectChoices }) {
  const { can, project: p } = e;
  const packs = packageOptions(e.packages);
  const code = (id: string | null) => e.packages.find((w) => w.id === id)?.code;
  const requirement = (r?: Requirement): FieldSpec[] => [
    text('wording', 'What is required, in the source’s own words', r?.wording, { type: 'textarea', required: true }),
    pick('source_kind', 'Source', opts(SOURCE_KINDS), { required: true, defaultValue: r?.source_kind ?? '' }),
    pick('source_document_id', 'Registered source document', choices.documents, { defaultValue: r?.source?.id ?? '' }),
    upload(p.id, 'source_document_id', 'Or add the source file', 'FILE.A20'),
    text('clause', 'Clause or page', r?.clause), packageField(packs, r?.package_id), text('location', 'Place', r?.location),
    text('criterion', 'Acceptance criterion', r?.criterion, { type: 'textarea' }), text('unit', 'Unit', r?.unit), text('method', 'How it is proven', r?.method), text('acceptance_by', 'Who accepts it', r?.acceptance_by),
  ];
  const input = (i?: DesignInput): FieldSpec[] => [
    text('name', 'What must be known', i?.name, { required: true, help: 'For example the static head at the pump room.' }),
    text('value', 'Value', i?.value, { help: 'Leave empty when it is not known. Do not guess.' }), text('unit', 'Unit', i?.unit, { help: 'Write “none” for a value without a unit.' }),
    { name: 'owner_id', label: 'Who must verify it', type: 'person', required: true, excludePersonIds: [can.me], defaultValue: i?.owner_id === can.me ? '' : i?.owner_id ?? '' },
    { name: 'is_critical', label: 'Critical: documents that use it wait until it is verified', type: 'checkbox', defaultValue: i?.is_critical ?? false },
    text('need_by', 'Needed by', i?.need_by, { type: 'date' }), text('origin', 'Where the value comes from', i?.origin), text('intended_use', 'What it is used for', i?.intended_use), text('observed_on', 'Observed on', i?.observed_on, { type: 'date' }),
    upload(p.id, 'source_document_id', 'Source file', 'FILE.A20'), packageField(packs, i?.package_id), { ...note('Note', false), defaultValue: i?.note ?? '' },
  ];
  const question = (q?: Rfi): FieldSpec[] => [
    text('question', 'Question', q?.question, { type: 'textarea', required: true }), text('respondent', 'Who must answer', q?.respondent, { required: true }), text('required_by', 'Answer needed by', q?.required_by, { type: 'date', required: true }),
    text('proposed_option', 'Our proposal', q?.proposed_option, { type: 'textarea' }),
    { name: 'owner_id', label: 'Who follows it up', type: 'person', defaultValue: q?.owner_id ?? can.me },
    { name: 'package_ids', label: 'Work packages', type: 'multiselect', options: packs, defaultValue: q?.package_ids ?? [] },
    ...(q ? [] : [{ name: 'held_document_ids', label: 'Documents that wait for the answer', type: 'multiselect', options: choices.documents } as FieldSpec]),
    upload(p.id, 'document_id', 'Sent question or sketch', 'FILE.A25'), text('sent_on', 'Sent on', q?.sent_on, { type: 'date' }), text('sent_reference', 'Our letter or message reference', q?.sent_reference),
  ];
  const inputs = e.inputs ?? [], rfis = e.rfis ?? [], reqs = (e.requirements ?? []) as Requirement[];
  return (
    <>
      {e.impacts?.length ? <Section title="Effects of changes" count={e.impacts.length} className="mb-5"><Impacts items={e.impacts} can={can} /></Section> : null}

      <Section title="Questions" count={rfis.length} className="mb-5" action={can.member ? <Action label="Ask a question" size="sm" operation="rfi.save" base={{ project_id: p.id }} fields={question()} /> : null}>
        {rfis.length ? rfis.map((q) => (
          <div key={q.id} id={q.id} className="scroll-mt-20 border-b border-rule px-4 py-3 text-sm">
            <div className="flex flex-wrap items-center gap-2"><span className="num text-muted">{q.ref}</span><StateBadge kind="rfi" state={q.state} />{q.overdue ? <Badge tone="danger">Answer overdue</Badge> : null}</div>
            <p className="mt-1 font-semibold whitespace-pre-wrap">{q.question}</p>
            <p className="mt-1 text-muted">To {q.respondent} · needed by <span className="num">{fmtDate(q.required_by)}</span>{q.original_required_by !== q.required_by ? <span className="num"> (first asked for {fmtDate(q.original_required_by)})</span> : null} · follow-up {q.owner_name}{q.packages ? ` · ${q.packages}` : ''}</p>
            {q.proposed_option ? <p className="mt-1">Our proposal: {q.proposed_option}</p> : null}
            {q.document ? <p><DocRef doc={q.document} /></p> : null}
            {q.held.length ? <p className="mt-1">Waiting for it: {q.held.map((d) => d.ref).join(', ')}</p> : null}
            {q.response ? <p className="mt-2 border-l-4 border-rule pl-3 whitespace-pre-wrap">{q.response}</p> : null}
            {q.response_document ? <p><DocRef doc={q.response_document} files /></p> : null}
            {q.disposition ? <p className="mt-1"><span className="font-semibold">{DISPOSITIONS[q.disposition]}.</span> {q.disposition_note} <span className="text-muted">· {q.settled_by_name}</span></p> : null}
            {can.member && ['open', 'answered'].includes(q.state) ? (
              <div className="mt-2 flex flex-wrap gap-2">
                {q.state === 'open' ? <Action label="Record the answer" size="sm" operation="rfi.answer" base={{ rfi_id: q.id }} description="Recording the answer releases nothing. Someone still states what it means." fields={[note('Answer, in their own words', true, 'response'), upload(p.id, 'document_id', 'Written answer', 'FILE.A25', { required: true })]} /> : null}
                {q.state === 'answered' ? <Action label="State what it means" size="sm" variant="primary" operation="rfi.settle" base={{ rfi_id: q.id }} fields={[pick('disposition', 'Effect of the answer', opts(DISPOSITIONS), { required: true }), note('Explanation')]} /> : null}
                {q.state === 'open' ? <Action label="Edit" size="sm" operation="rfi.save" base={{ rfi_id: q.id }} fields={question(q)} /> : null}
                {can.manager ? <Action label="Withdraw" size="sm" operation="rfi.settle" base={{ rfi_id: q.id, disposition: 'withdrawn' }} fields={[note('Reason')]} /> : null}
              </div>
            ) : null}
          </div>
        )) : <Empty>No question has been asked.</Empty>}
      </Section>

      <Section title="Design values" count={inputs.length} className="mb-5" action={can.member ? <Action label="Add a value" size="sm" operation="input.save" base={{ project_id: p.id }} description="Someone else verifies what you enter. Until then it counts as an assumption." fields={input()} /> : null}>
        {inputs.length ? inputs.map((i) => (
          <div key={i.id} id={i.id} className="scroll-mt-20 border-b border-rule px-4 py-3 text-sm">
            <div className="flex flex-wrap items-center gap-2"><span className="num text-muted">{i.ref}</span><StateBadge kind="design_input" state={i.state} />{i.is_critical ? <Badge tone="gold">Critical</Badge> : null}</div>
            <p className="mt-1"><span className="font-semibold">{i.name}:</span> <span className="num">{i.value ? `${i.value}${i.unit && i.unit !== 'none' ? ` ${i.unit}` : ''}` : 'not known yet'}</span></p>
            <p className="mt-1 text-muted">{i.state === 'verified' ? `Verified by ${i.owner_name}` : `${i.owner_name} must verify it`}{i.need_by && i.state !== 'verified' ? <span className="num"> by {fmtDate(i.need_by)}</span> : null}{i.origin ? ` · ${i.origin}` : ''}{code(i.package_id) ? ` · ${code(i.package_id)}` : ''}{i.revision > 1 ? ` · changed ${i.revision - 1} ${i.revision === 2 ? 'time' : 'times'}` : ''}</p>
            {i.intended_use ? <p>Used for: {i.intended_use}</p> : null}
            {i.source ? <p><DocRef doc={i.source} files /></p> : null}
            {i.used_by.length ? <p>Used in: {i.used_by.map((d) => d.ref).join(', ')}</p> : null}
            <div className="mt-2 flex flex-wrap gap-2 empty:hidden">
              {i.owner_id === can.me && i.state !== 'verified' ? <Action label={i.state === 'missing' ? 'Supply the value' : 'Verify'} size="sm" variant="primary" operation="input.verify" base={{ input_id: i.id }} title={i.name} fields={[text('value', 'Value', i.value, { required: true }), text('unit', 'Unit', i.unit, { required: true }), text('origin', 'How you established it', i.origin, { required: true, type: 'textarea' }), upload(p.id, 'source_document_id', 'Evidence', 'FILE.A20')]} /> : null}
              {can.member ? <Action label={i.state === 'verified' ? 'The value changed' : 'Edit'} size="sm" operation="input.save" base={{ input_id: i.id }} description={i.state === 'verified' ? 'It must be verified again, and everything that uses it is listed for assessment.' : undefined} fields={input(i)} /> : null}
            </div>
          </div>
        )) : <Empty>No design value is on record.</Empty>}
      </Section>

      <Section title="Requirements" count={reqs.length} className="mb-5" action={can.member ? <Action label="Add a requirement" size="sm" operation="requirement.save" base={{ project_id: p.id }} description="Copy the wording from the signed source. An independent reviewer confirms it." fields={requirement()} /> : null}>
        {reqs.length ? reqs.map((r) => (
          <div key={r.id} id={r.id} className="scroll-mt-20 border-b border-rule px-4 py-3 text-sm">
            <div className="flex flex-wrap items-center gap-2"><span className="num text-muted">{r.ref}</span><StateBadge kind="requirement" state={r.state} /></div>
            <p className="mt-1 font-semibold whitespace-pre-wrap">{r.wording}</p>
            <p className="mt-1 text-muted">{[SOURCE_KINDS[r.source_kind], r.clause, code(r.package_id), r.location].filter(Boolean).join(' · ')}</p>
            {r.source ? <p><DocRef doc={r.source} files /></p> : null}
            {r.criterion ? <p>Accepted when: {r.criterion}{r.unit ? ` (${r.unit})` : ''}</p> : null}
            {r.method || r.acceptance_by ? <p className="text-muted">{[r.method ? `Proven by ${r.method}` : null, r.acceptance_by ? `accepted by ${r.acceptance_by}` : null].filter(Boolean).join(', ')}</p> : null}
            {r.state === 'draft' && r.missing ? <p className="mt-1 text-danger">Still missing: {r.missing}</p> : null}
            {r.decision_note ? <p className="mt-1">{r.decided_by_name}: {r.decision_note}</p> : null}
            <div className="mt-2 flex flex-wrap gap-2 empty:hidden">
              {r.state === 'draft' && can.checker && r.created_by !== can.me ? (
                <>
                  {!r.missing ? <Action label="Confirm" size="sm" variant="primary" operation="requirement.decide" base={{ requirement_id: r.id, outcome: 'confirm' }} fields={[note('Note', false)]} description="Confirm that the wording and criterion match the source." /> : null}
                  <Action label="Return" size="sm" operation="requirement.decide" base={{ requirement_id: r.id, outcome: 'return' }} fields={[note('What must be corrected')]} />
                </>
              ) : null}
              {r.state === 'draft' && can.member ? <Action label="Edit" size="sm" operation="requirement.save" base={{ requirement_id: r.id }} fields={requirement(r)} /> : null}
              {r.state !== 'withdrawn' && (can.manager || can.checker) ? <Action label="Withdraw" size="sm" operation="requirement.decide" base={{ requirement_id: r.id, outcome: 'withdraw' }} fields={[note('Reason')]} /> : null}
            </div>
          </div>
        )) : <Empty>No requirement is on record.</Empty>}
      </Section>

      <Section title="Where the basis is used" count={e.links?.length ?? 0}>
        {e.links?.length ? e.links.map((l) => <Row key={l.id}><DocRef doc={l.document} /> <span className="text-muted">relies on</span> {l.used}</Row>) : <Empty>No document is linked to its basis yet. Open a drawing or calculation to link it.</Empty>}
      </Section>
    </>
  );
}
