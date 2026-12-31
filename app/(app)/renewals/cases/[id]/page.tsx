import Link from 'next/link';
import { notFound } from 'next/navigation';
import { readableDocuments } from '@/lib/data';
import { fmtDate, fmtDateTime, fmtRelative } from '@/lib/format';
import { getMe } from '@/lib/session';
import { read } from '@/lib/core/queries';
import { asOptions, KINDS, ORIGINAL_CUSTODY, PROBLEMS, VISIT_OUTCOMES, type RenewalCaseDetail } from '@/lib/renewals';
import { Action, type FieldSpec } from '@/components/action';
import { GateList, History } from '@/components/decision';
import { DocLink, originalCustodyOptions, Originals, sourceFields, SourceTable, TimeLeft } from '@/components/renewal';
import { Button } from '@/components/ui/button';
import { Badge, Empty, Facts, PageHeader, Row, Section, Split, StateBadge } from '@/components/ui/display';
import { StepPanel } from '@/components/buying/steps';
import { Journey } from '@/components/buying/journey';

export const metadata = { title: 'Renewal case' };

const evidence = (name: string, label: string, required: boolean): FieldSpec => ({ name, label, type: 'files', required, register: { target: 'document_id', fixedClass: 'FILE.C02', single: true } });

export default async function RenewalCasePage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const me = await getMe();
  const d = /^[0-9a-f-]{36}$/i.test(id) ? await read<RenewalCaseDetail | null>('get_renewal_case', { p_id: id }) : null;
  if (!d) notFound();
  const { case: c, renewal: r, task: t, can, basis } = d;
  const base = { case_id: c.id };
  const full = basis !== null;
  const latest = d.replacements[0] ?? null;
  const working = can.work && ['assigned', 'ready', 'active', 'correction'].includes(t?.state ?? '');
  const step = can.acknowledge ? 'Accept the assignment.' : can.assign ? 'Assign a processor. The deadline has not moved.' : can.confirm_custody ? 'Confirm where the originals are.' : can.settle_fee ? 'Record the settlement of the fee.' : d.next.text;
  const mine = can.assign || can.confirm_custody || can.settle_fee || can.acknowledge || working;
  const planned = d.visits.filter((v) => v.state === 'planned');
  const readable = await readableDocuments([...d.filings.map((f) => f.document_id), ...d.visits.map((v) => v.document_id), ...d.originals.flatMap((o) => [o.document_id, ...o.movements.map((m) => m.evidence_document_id)])]);

  const submit = (
    <Action label="Submit the replacement" variant={c.state === 'open' ? 'secondary' : 'primary'} operation="renewal.submit" base={base}
      description="Enter what the new document says. The verifier compares it with the current record. A filing receipt is not a replacement."
      fields={[...sourceFields(basis, { replacement: true, fileRequired: true }),
        { name: 'original_custody', label: 'Where the originals are', type: 'select', required: true, options: originalCustodyOptions }, { name: 'note', label: 'Note for the verifier', type: 'textarea' }]} />
  );

  return (
    <>
      <div>
        <PageHeader back={full ? { href: `/renewals/${r.id}`, label: r.ref } : { href: '/renewals', label: 'Renewals' }} kicker={<>{c.ref} · {KINDS[r.kind]}</>} title={r.title} state={<>
            <StateBadge kind="renewal_case" state={c.state} />
            {t?.state === 'blocked' ? <Badge tone="danger">On hold</Badge> : null}
            {!c.closed_at ? <TimeLeft days={c.days_left} started /> : null}
            {c.custody_open ? <Badge tone="warn">Originals to confirm</Badge> : null}
            {c.fee_open ? <Badge tone="warn">Fee open</Badge> : null}
          </>} />
      </div>

      <Journey kind="renewal_case" state={c.state} history={d.history} />
      <StepPanel text={step} reviews={[d.review]} decide="Compare the replacement with the current record, then decide." wait={d.next.text} idle={Boolean(c.closed_at) && !mine} holder={d.next.holder_names} mine={mine}>
        {can.acknowledge && t ? <Action label="Accept the assignment" variant="primary" operation="task.acknowledge" base={{ task_id: t.id, expected_version: t.version }} /> : null}
        {can.work ? (
          <>
            {c.state !== 'open' ? submit : null}
            <Action label={c.state === 'open' ? 'Record the filing' : 'Record another filing'} variant={c.state === 'open' ? 'primary' : 'secondary'} operation="renewal.file" base={base}
              description="This records that the application was handed in. The current expiry does not change."
              fields={[
                { name: 'application_ref', label: 'Application or receipt number', required: true }, evidence('receipt', 'Receipt (scan or photo)', true),
                { name: 'filed_on', label: 'Filed on', type: 'date', help: 'Left empty, today.' }, { name: 'external_contact', label: 'Contact at the office' },
                { name: 'required_response', label: 'What the office still needs or will issue', type: 'textarea' }, { name: 'next_check_at', label: 'Next check with the office', type: 'datetime', required: true },
              ]} />
            {c.state === 'filed' ? <Action label="Record a follow-up" variant="primary" operation="renewal.follow_up" base={base} fields={[{ name: 'update', label: 'What the office said', type: 'textarea', required: true }, { name: 'next_check_at', label: 'Next check', type: 'datetime', required: true }]} /> : null}
            {c.state === 'open' ? submit : null}
          </>
        ) : null}
        {can.assign ? <Action label="Assign a processor" variant="primary" operation="renewal.assign" base={base} fields={[{ name: 'processor_id', label: 'Processor', type: 'select', required: true, options: d.eligible.processors }]} /> : null}
        {can.confirm_custody ? <Action label="Confirm the originals" variant="primary" operation="renewal.confirm_custody" base={base} description="State what happened to the old original and where the new one is." fields={[{ name: 'disposition', label: 'Old and new originals', type: 'textarea', required: true }]} /> : null}
        {can.settle_fee ? <Action label="Record the settlement" variant="primary" operation="renewal.link_fee" base={{ ...base, settled: true }} description="This closes the fee follow-up only. It does not renew anything." fields={[{ name: 'fee_reference', label: 'Finance record reference', required: true, defaultValue: c.fee_reference ?? '' }]} /> : null}
        {can.handover && t ? <Action label="Hand over" operation="task.transfer" base={{ task_id: t.id, expected_version: t.version }} description="The receipt, appointments, originals and history stay on this case. The new processor accepts it first."
          fields={[{ name: 'owner_id', label: 'New processor', type: 'select', required: true, options: d.eligible.processors.filter((p) => p.value !== c.processor_id && p.value !== c.verifier_id) }, { name: 'reason', label: 'Reason', type: 'textarea', required: true }, { name: 'handover', label: 'Handover notes', type: 'textarea', required: true }]} /> : null}
        {can.link_fee ? <Action label={c.fee_reference ? 'Change the fee record' : 'Link the fee record'} operation="renewal.link_fee" base={base} description="Only the reference. The amount stays in the finance record." fields={[{ name: 'fee_reference', label: 'Finance record reference', required: true, defaultValue: c.fee_reference ?? '' }]} /> : null}
        {can.report_problem ? <Action label="Report a problem" operation="renewal.report_problem" base={{ renewal_id: r.id }} description="Management decides the action. The case and its deadline stay visible." fields={[{ name: 'problem', label: 'Problem', type: 'select', required: true, options: asOptions(PROBLEMS) }, { name: 'explanation', label: 'Explanation', type: 'textarea', required: true }]} /> : null}
        {(can.block || t?.state === 'blocked') && t && full && (t.state === 'blocked' || c.processor_id === me.person.id) ? <Button asChild variant="secondary"><Link href={`/tasks/${t.id}`}>{t.state === 'blocked' ? 'See the hold' : 'Report a hold on the task'}</Link></Button> : null}
      </StepPanel>

      <Split side={
        <>
          <Section title="Details">
            <Facts items={[
              ['Deadline', fmtDate(c.deadline)], c.original_deadline !== c.deadline ? ['First deadline', fmtDate(c.original_deadline)] : null,
              t?.correction_due_at ? ['Correction due', fmtDateTime(t.correction_due_at)] : null,
              c.next_check_at && c.state === 'filed' ? ['Next check', `${fmtDateTime(c.next_check_at)} (${fmtRelative(c.next_check_at)})`] : null,
              ['Processor', c.processor ?? 'Not assigned'], ['Backup', r.backup_name ?? 'None named'], ['Verifier', c.verifier ?? 'Management'], ['Escalation', r.escalation_name ?? 'Management'],
              ['Issuing office', r.issuing_office], ['Opened', `${fmtDateTime(c.opened_at)}${c.opened_via === 'scheduler' ? ' automatically' : ` by ${c.opened_by_name}`}`],
              ['Fee request', r.fee_route], ['Fee record', c.fee_reference ? `${c.fee_reference} (${c.fee_state === 'settled' ? 'settled' : 'open with finance'})` : null],
              full ? ['Obligation', <Link key="r" href={`/renewals/${r.id}`} className="font-semibold text-brand underline-offset-4 hover:underline">{r.ref}</Link>] : null,
              full && t ? ['Task', <Link key="t" href={`/tasks/${t.id}`} className="font-semibold text-brand underline-offset-4 hover:underline">{t.ref}</Link>] : null,
              c.custody_checked_at ? ['Originals confirmed', `${c.custody_checked_by_name}, ${fmtDateTime(c.custody_checked_at)}: ${c.custody_note}`] : null,
              c.closed_at ? ['Closed', fmtDateTime(c.closed_at)] : null,
            ]} />

          </Section>
          {full ? <Section title="History" count={d.history.length}><History events={d.history} /></Section> : null}
        </>
      }>
        {full && basis ? (
          <Section id="decision" title={latest ? 'Current record and replacement' : 'Current record'} action={latest ? <StateBadge kind="renewal_source" state={latest.state} /> : null}>
            <SourceTable current={basis} next={latest} />
            {latest ? (
              <Row>
                <p>{latest.proposed_by_name} · <span className="num">{fmtDateTime(latest.proposed_at)}</span>{latest.original_custody ? ` · ${ORIGINAL_CUSTODY[latest.original_custody]}` : ''}</p>
                {latest.note ? <p className="whitespace-pre-wrap">{latest.note}</p> : null}
                {latest.state === 'returned' ? <p className="mt-1 font-semibold text-danger">Returned: {latest.decision_note}</p> : null}
              </Row>
            ) : null}
            {d.review && d.review.request.state === 'open' ? <GateList approval={d.review} /> : null}
          </Section>
        ) : null}

        {basis?.checklist ? <Section title="Preparation checklist"><p className="px-4 py-3 text-sm whitespace-pre-wrap">{basis.checklist}</p></Section> : null}

        {full ? (
          <>
            <Section title="Filings" count={d.filings.length}>
              {d.filings.length ? d.filings.map((f) => (
                <Row key={f.id}>
                  <p><span className="font-semibold">{f.application_ref}</span> <span className="num text-muted">filed {fmtDate(f.filed_on)} · {f.recorded_by_name}</span></p>
                  {f.external_contact ? <p className="text-muted">Contact: {f.external_contact}</p> : null}
                  {f.required_response ? <p className="whitespace-pre-wrap">{f.required_response}</p> : null}
                  {readable.has(f.document_id) ? <p className="mt-1"><DocLink id={f.document_id}>Receipt</DocLink></p> : null}
                </Row>
              )) : <Empty>Nothing has been filed yet.</Empty>}
            </Section>

            <Section title="Office visits" count={d.visits.length} action={can.visit ? (
              <Action label="Plan a visit" size="sm" operation="renewal.plan_visit" base={base} fields={[{ name: 'purpose', label: 'Purpose', required: true }, { name: 'scheduled_at', label: 'Date and time', type: 'datetime', required: true }, { name: 'office', label: 'Office', defaultValue: r.issuing_office }]} />
            ) : null}>
              {d.visits.length ? d.visits.map((v) => (
                <Row key={v.id}>
                  <div className="flex flex-wrap items-center gap-2"><Badge tone={v.state === 'planned' ? 'info' : 'neutral'}>{v.outcome ? VISIT_OUTCOMES[v.outcome] : v.state === 'planned' ? 'Planned' : 'Cancelled'}</Badge><span className="num font-semibold">{fmtDateTime(v.scheduled_at)}</span></div>
                  <p className="mt-1">{v.purpose} · {v.office}</p>
                  {v.notes ? <p className="text-muted whitespace-pre-wrap">{v.notes}</p> : null}
                  {v.document_id && readable.has(v.document_id) ? <DocLink id={v.document_id}>Visit evidence</DocLink> : null}
                  {can.visit && planned.some((p) => p.id === v.id) ? (
                    <div className="mt-2"><Action label="Record the result" operation="renewal.record_visit" base={{ visit_id: v.id }} fields={[
                      { name: 'outcome', label: 'Result', type: 'select', required: true, options: asOptions(VISIT_OUTCOMES) }, { name: 'notes', label: 'What happened', type: 'textarea', required: true },
                      evidence('proof', 'Evidence', false), { name: 'next_appointment_at', label: 'Further appointment', type: 'datetime' },
                    ]} /></div>
                  ) : null}
                </Row>
              )) : <Empty>No visits planned.</Empty>}
            </Section>
          </>
        ) : null}

        {full || can.confirm_custody ? (
          <Section title="Originals" count={d.originals.length}>
            <Originals items={d.originals} readable={readable} empty="No paper original is recorded. Deposit it on the obligation page." />
          </Section>
        ) : null}

        {d.replacements.length > 1 ? (
          <Section title="Earlier submissions" count={d.replacements.length - 1}>
            {d.replacements.slice(1).map((s) => (
              <Row key={s.id}>
                <div className="flex flex-wrap items-center gap-2"><StateBadge kind="renewal_source" state={s.state} /><span className="num text-muted">{fmtDateTime(s.proposed_at)} · {s.proposed_by_name}</span></div>
                {s.document ? <p className="mt-1"><DocLink id={s.document.id}>{s.document.ref} {s.document.title}</DocLink></p> : null}
                {s.decision_note ? <p className="mt-1 text-muted">{s.decided_by_name}: {s.decision_note}</p> : null}
              </Row>
            ))}
          </Section>
        ) : null}
      </Split>
    </>
  );
}
