import Link from 'next/link';
import { fmtDate } from '@/lib/format';
import type { ProjectChoices } from '@/lib/data';
import { DUTIES, HANDOVER_CLASS, opts, type EngineeringFile, type HandoverSection } from '@/lib/engineering';
import { Action, type FieldSpec } from '@/components/action';
import { Badge, Empty, Row, RowLink, Section, StateBadge } from '@/components/ui/display';
import { Blockers, DocRef, LINK, note, pick, text, upload } from './shared';

export function HandoverView({ e, choices }: { e: EngineeringFile; choices: ProjectChoices }) {
  const { can, project: p } = e;
  const sections = e.sections ?? [], duties = e.obligations ?? [];
  const fields = (s?: HandoverSection): FieldSpec[] => [
    text('name', 'Section', s?.name, { required: true, help: 'What the client receives together, for example the fountain basin.' }), { name: 'package_ids', label: 'Work packages it covers', type: 'multiselect', required: true, options: choices.packages, defaultValue: s?.package_ids ?? [] },
    { name: 'required', label: 'The project cannot be handed over without it', type: 'checkbox', defaultValue: s?.required ?? true }, text('planned_visit', 'Planned client visit', s?.planned_visit, { type: 'date' }),
  ];
  return (
    <>
      <Section title="Before the project can be handed over" className="mb-5"><Blockers items={e.blockers ?? []} clear="Nothing technical is open. The project owner can request handover on the project page." /></Section>
      {sections.map((s) => (
        <Section key={s.id} id={s.id} title={<><span className="num text-muted">{s.ref}</span> {s.name}</>} className="mb-5 scroll-mt-20" action={<StateBadge kind="handover" state={s.state} />}>
          <Row className="text-muted">{s.package_codes}{s.planned_visit ? <span className="num"> · client visit {fmtDate(s.planned_visit)}</span> : null}{s.required ? '' : ' · optional'}</Row>
          {s.items.map((h) => (
            <Row key={h.id}>
              <div className="flex flex-wrap items-center gap-2"><span className="font-semibold">{h.title}</span><StateBadge kind="handover_item" state={h.state} /></div>
              {h.document ? <p><DocRef doc={h.document} files /></p> : null}
              {h.note ? <p>{h.note}</p> : null}
              {h.provided_by_name && h.state !== 'missing' ? <p className="text-muted">Provided by {h.provided_by_name}{h.decided_by_name ? `, checked by ${h.decided_by_name}` : ''}</p> : null}
              {s.state === 'preparing' ? (
                <div className="mt-2 flex flex-wrap gap-2 empty:hidden">
                  {h.state === 'provided' && h.provided_by !== can.me && (can.manager || can.checker) ? <>
                    <Action label="Accept" size="sm" variant="primary" operation="handover.check" base={{ item_id: h.id, outcome: 'accept' }} fields={[note('Note', false)]} />
                    <Action label="Return" size="sm" operation="handover.check" base={{ item_id: h.id, outcome: 'return' }} fields={[note('What is missing')]} />
                  </> : null}
                  {can.member ? <Action label={h.state === 'missing' ? 'Provide' : 'Replace'} size="sm" operation="handover.provide" base={{ item_id: h.id }} title={h.title} fields={[
                    { name: 'not_applicable', label: 'This does not apply to the section', type: 'checkbox' },
                    { ...pick('document_id', 'Registered record', choices.documents), showIf: { field: 'not_applicable', equals: false } },
                    { ...upload(p.id, 'document_id', 'Or add the file', HANDOVER_CLASS[h.kind] ?? 'FILE.A63'), showIf: { field: 'not_applicable', equals: false } },
                    note('Note, or why it does not apply', false),
                  ]} /> : null}
                </div>
              ) : null}
            </Row>
          ))}
          {s.blockers.length ? <><Row className="font-semibold">Still open in this section</Row><Blockers items={s.blockers} /></> : null}
          {s.state === 'accepted' ? (
            <Row><p>Accepted by {s.accepted_by_client} <span className="num">on {fmtDate(s.effective_on)}</span>{s.acceptance === 'conditional' ? <> <Badge tone="gold">With conditions</Badge></> : null}. Service duty with {s.service_owner_name}.</p>{s.conditions ? <p>{s.conditions}</p> : null}{s.acceptance_document ? <p><DocRef doc={s.acceptance_document} files /></p> : null}</Row>
          ) : null}
          <div className="flex flex-wrap gap-2 px-4 py-3 empty:hidden">
            {s.request_id ? <Link className={`${LINK} inline-flex min-h-11 items-center`} href={`/approvals/${s.request_id}`}>Technical decision</Link> : null}
            {can.manager && s.state === 'preparing' ? <>
              {!s.blockers.length ? <Action label="Send for the technical decision" size="sm" variant="primary" operation="handover.request" base={{ section_id: s.id }} fields={[note('Note', false)]} /> : null}
              <Action label="Edit" size="sm" operation="handover.section" base={{ section_id: s.id }} fields={fields(s)} />
            </> : null}
            {can.manager && s.state === 'approved' ? <Action label="Record the client’s acceptance" size="sm" variant="primary" operation="handover.accept" base={{ section_id: s.id }} description="Attach what the client signed." fields={[
              pick('acceptance', 'Acceptance', [{ value: 'complete', label: 'Complete' }, { value: 'conditional', label: 'With conditions' }], { required: true }), text('accepted_by_client', 'Who signed for the client', '', { required: true }), text('effective_on', 'Effective on', e.today, { type: 'date', required: true }),
              upload(p.id, 'document_id', 'Signed acceptance', 'FILE.A63', { required: true }), { name: 'service_owner_id', label: 'Who holds the service duty', type: 'person', required: true }, { ...note('Conditions and open items', true, 'conditions'), showIf: { field: 'acceptance', equals: 'conditional' } },
            ]} /> : null}
          </div>
        </Section>
      ))}
      {can.manager ? <div className="mb-5"><Action label="Add a section" operation="handover.section" base={{ project_id: p.id }} fields={fields()} /></div> : null}
      {!sections.length ? <Section className="mb-5"><Empty>No handover section is defined yet.</Empty></Section> : null}
      <Section title="Duties that remain" count={duties.length} action={can.manager ? <Action label="Add a duty" size="sm" operation="handover.obligation" base={{ project_id: p.id }} description="Opens a task with an owner and a date." fields={[
        pick('kind', 'Kind', opts(DUTIES), { required: true }), text('title', 'What must be done', '', { required: true }), pick('section_id', 'Section', sections.map((s) => ({ value: s.id, label: `${s.ref} ${s.name}` }))), { name: 'owner_id', label: 'Who is responsible', type: 'person', required: true }, { name: 'due_at', label: 'Due', type: 'datetime', required: true }, note('Evidence that closes it', false, 'evidence'),
      ]} /> : null}>
        {duties.length ? duties.map((o) => {
          const right = <><StateBadge kind="task" state={o.task_state} /><span className="num text-muted">{fmtDate(o.due_at)}</span></>;
          return o.task_readable ? <RowLink key={o.id} href={`/tasks/${o.task_id}`} refText={`${o.task_ref} · ${DUTIES[o.kind]}`} title={o.title} meta={<span>With {o.owner}</span>} right={right} />
            : <Row key={o.id} className="flex items-start gap-3"><div className="min-w-0 flex-1"><p className="text-xs text-muted">{DUTIES[o.kind]}</p><p className="text-base font-semibold">{o.title}</p><p className="text-muted">With {o.owner}</p></div><div className="flex flex-col items-end gap-1">{right}</div></Row>;
        }) : <Empty>No remaining duty is recorded.</Empty>}
      </Section>
    </>
  );
}
