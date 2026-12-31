import Link from 'next/link';
import { notFound } from 'next/navigation';
import { readableDocuments } from '@/lib/data';
import { fmtDate, fmtDateTime } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { asOptions, KINDS, PROBLEMS, type RenewalDetail } from '@/lib/renewals';
import { Action } from '@/components/action';
import { History } from '@/components/decision';
import { depositFields, DocLink, Originals, peopleFields, sourceFields, SourceTable, TimeLeft, TimeMeter } from '@/components/renewal';
import { Button } from '@/components/ui/button';
import { Empty, Facts, PageHeader, Row, RowLink, Section, Split, StateBadge } from '@/components/ui/display';
import { StepPanel } from '@/components/buying/steps';

export const metadata = { title: 'Renewal' };

export default async function RenewalPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = /^[0-9a-f-]{36}$/i.test(id) ? await read<RenewalDetail | null>('get_renewal', { p_id: id }) : null;
  if (!d) notFound();
  const { renewal: r, can, verified, open_source: entry } = d;
  const base = { renewal_id: r.id };
  const openCase = d.cases.find((c) => !c.closed_at);
  const last = d.sources.find((s) => !s.case_id);
  const returned = !entry && last?.state === 'returned' ? last : null;
  const documents = new Map(d.sources.filter((s) => s.document).map((s) => [s.document!.id, `${s.document!.ref} ${s.document!.title}`]));
  const readable = await readableDocuments([...documents.keys(), ...d.originals.flatMap((o) => o.movements.map((m) => m.evidence_document_id))]);

  const next = r.state === 'ended' ? { text: 'This obligation has ended. No reminders run for it.', holder: null }
    : entry?.state === 'pending' ? { text: can.verify ? 'Compare the entry with the official source, then verify or return it.' : 'The verifier compares the entry with the official source.', holder: r.verifier_name }
    : entry?.state === 'incomplete' ? { text: `Complete the missing information: ${entry.missing}.`, holder: r.processor_name }
    : returned ? { text: 'Correct the entry and send it again.', holder: returned.proposed_by_name }
    : openCase ? { text: 'A renewal is in progress.', holder: openCase.processor }
    : { text: `Preparation starts on ${fmtDate(r.prepare_on)}.`, holder: r.processor_name };

  return (
    <>
      <div>
        <PageHeader back={{ href: '/renewals', label: 'Renewals' }} kicker={<>{r.ref} · {KINDS[r.kind]}</>} title={r.title} state={<><StateBadge kind="renewal" state={r.state} />{r.state !== 'ended' && r.deadline ? <TimeLeft days={r.days_left} prepareOn={r.prepare_on} /> : null}</>} />
      </div>

      <StepPanel text={next.text} holder={next.holder} idle={r.state === 'ended' || (!entry && !returned && !openCase)} mine={can.verify || (can.edit && (entry?.state === 'incomplete' || Boolean(returned)))} to={!entry && !returned && openCase && { href: `/renewals/cases/${openCase.id}`, label: `Open case ${openCase.ref}` }}>
        {can.verify && entry ? (
          <>
            <Action label="Verify" variant="primary" operation="renewal.verify" base={{ source_id: entry.id, outcome: 'verify' }} description="Reminders and renewal cases will rely on these dates."
              fields={[{ name: 'source_checked', label: 'I compared the name, number, scope and dates with the official source', type: 'checkbox' }, { name: 'note', label: 'How it was checked', type: 'textarea', required: true }]} />
            <Action label="Return for correction" variant="primary" operation="renewal.verify" base={{ source_id: entry.id, outcome: 'return' }} fields={[{ name: 'note', label: 'What must be corrected', type: 'textarea', required: true }]} />
          </>
        ) : null}
        {openCase && (entry || returned) ? <Button asChild variant="secondary"><Link href={`/renewals/cases/${openCase.id}`}>Open case {openCase.ref}</Link></Button> : null}
        {can.edit ? (
          <Action label={entry?.state === 'incomplete' ? 'Complete the entry' : returned ? 'Correct the entry' : 'Correct the source or dates'} variant={entry?.state === 'incomplete' || returned ? 'primary' : 'secondary'} operation="renewal.save" base={base}
            description="The verified dates stay in force until the verifier accepts the new entry." fields={[...sourceFields(entry ?? returned ?? verified), { name: 'note', label: 'Reason for the change', type: 'textarea' }]} />
        ) : null}
        {can.open_case ? <Action label="Start the renewal now" operation="renewal.open" base={base} redirectTo="/renewals/cases/{case_id}" confirm="This opens the renewal case before its preparation date and assigns the processor." /> : null}
        {can.set_people ? <Action label="Change the people" operation="renewal.set_people" base={base} description="This applies from the next case. Hand an open case over on the case itself." fields={[...peopleFields(d.eligible, r), { name: 'reason', label: 'Reason', type: 'textarea', required: true }]} /> : null}
        {can.report_problem && !openCase ? <Action label="Report a problem" operation="renewal.report_problem" base={base} description="Management decides the action. The obligation stays visible." fields={[{ name: 'problem', label: 'Problem', type: 'select', required: true, options: asOptions(PROBLEMS) }, { name: 'explanation', label: 'Explanation', type: 'textarea', required: true }]} /> : null}
        {can.end ? <Action label="End this obligation" variant="danger" operation="renewal.end" base={base} description="Reminders stop and an open case ends. The record and its history stay."
          fields={[{ name: 'reason', label: 'Reason', type: 'textarea', required: true }, { name: 'evidence', label: 'Supporting document', type: 'files', register: { target: 'document_id', fixedClass: 'FILE.C02', single: true } }]} /> : null}
      </StepPanel>

      <Split side={
        <>
          <Section title="Details">
            <Facts items={[
              ['Deadline', r.deadline ? fmtDate(r.deadline) : 'No verified date'],
              ['Preparation starts', fmtDate(r.prepare_on)],
              ['Issuing office', r.issuing_office], ['Site or branch', r.site],
              ['Project', r.project ? <Link key="p" className="font-semibold text-brand underline-offset-4 hover:underline" href={`/projects/${r.project.id}`}>{r.project.ref} {r.project.name}</Link> : null],
              ['Processor', r.processor_name], ['Backup', r.backup_name ?? 'None named'], ['Verifier', r.verifier_name], ['Escalation', r.escalation_name ?? 'Management'],
              ['Fee request', r.fee_route],
              r.ended_at ? ['Ended', `${fmtDateTime(r.ended_at)} by ${r.ended_by_name}: ${r.end_reason}`] : null,
            ]} />

          </Section>
          <Section title="History" count={d.history.length}><History events={d.history} /></Section>
        </>
      }>
        {returned ? <Section title="Returned for correction"><p className="px-4 py-3 text-sm whitespace-pre-wrap">{returned.decided_by_name}: {returned.decision_note}</p></Section> : null}
        {entry ? (
          <Section title={verified ? 'Proposed correction' : 'Entry to verify'} action={<StateBadge kind="renewal_source" state={entry.state} />}>
            {entry.note ? <p className="border-b border-rule px-4 py-3 text-sm">{entry.note}</p> : null}
            <SourceTable current={verified ?? entry} next={verified ? entry : null} />
          </Section>
        ) : null}

        {verified && !entry ? <Section title="Current record"><TimeMeter s={verified} /><SourceTable current={verified} /></Section> : null}
        {verified?.checklist ? <Section title="Preparation checklist"><p className="px-4 py-3 text-sm whitespace-pre-wrap">{verified.checklist}</p></Section> : null}
        <Section title="Renewal cases" count={d.cases.length}>
          {d.cases.length ? d.cases.map((c) => (
            <RowLink key={c.id} href={`/renewals/cases/${c.id}`} refText={c.ref} title={`${c.occurrence === 'review' ? 'Review' : 'Expiry'} ${fmtDate(c.cycle_date)}`}
              meta={<span>{c.closed_at ? `Closed ${fmtDate(c.closed_at)}` : `With ${c.processor ?? 'nobody'}`}</span>} right={<StateBadge kind="renewal_case" state={c.state} />} />
          )) : <Empty>No renewal has been opened yet.</Empty>}
        </Section>

        <Section title="Originals" count={d.originals.length} action={can.deposit && documents.size ? (
          <Action label="Deposit an original" size="sm" operation="custody.deposit" fields={depositFields([...documents].map(([value, label]) => ({ value, label })))} />
        ) : null}>
          <Originals items={d.originals} readable={readable} empty="No paper original is recorded for this obligation." />
        </Section>

        <Section title="Source history" count={d.sources.length}>
          {d.sources.map((s) => (
            <Row key={s.id}>
              <div className="flex flex-wrap items-center gap-2"><StateBadge kind="renewal_source" state={s.state} /><span className="num font-semibold">{s.non_expiring ? `Review ${fmtDate(s.next_review_on)}` : s.expiry_date ? `Expiry ${fmtDate(s.expiry_date)}` : 'No date'}</span>
                <span className="num text-muted">entered {fmtDateTime(s.proposed_at)} by {s.proposed_by_name}</span></div>
              {s.document ? <p className="mt-1"><DocLink id={s.document.id}><span className="num">{s.document.ref}</span> {s.document.title}</DocLink></p> : null}
              {s.decided_by_name ? <p className="mt-1 text-muted">{s.decided_by_name} · {fmtDateTime(s.decided_at)}{s.decision_note ? `: ${s.decision_note}` : ''}</p> : null}
            </Row>
          ))}
        </Section>
      </Split>
    </>
  );
}
