import Link from 'next/link';
import { notFound } from 'next/navigation';
import { projectChoices } from '@/lib/data';
import { fmtDateTime, fmtNumber, todayInCompanyTz } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { RESULTS, type SubmittalDetail } from '@/lib/engineering';
import { RecordStep } from '@/components/engineering/record';
import { Action } from '@/components/action';
import { GateList, History } from '@/components/decision';
import { LifeList, submittalFields } from '@/components/engineering/materials';
import { DocRef, Impacts, LINK } from '@/components/engineering/shared';
import { ProjectLink } from '@/components/project-link';
import { Empty, Facts, Notice, PageHeader, Row, Section, Split, StateBadge } from '@/components/ui/display';
import { Button } from '@/components/ui/button';
import { Table, Td, Th, Tr } from '@/components/ui/table';

export const metadata = { title: 'Submittal' };

export default async function SubmittalPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = /^[0-9a-f-]{36}$/i.test(id) ? await read<SubmittalDetail | null>('get_submittal', { p_id: id }) : null;
  if (!d) notFound();
  const { submittal: s, can, review } = d;
  const choices = await projectChoices(d.project.id);
  const editable = s.state === 'draft' || s.state === 'returned';
  const waiting = d.impacts.filter((m) => m.state === 'awaiting').length;
  const deciding = review?.request.state === 'open' && review.gates.some((g) => g.can_decide);
  const next = { draft: waiting ? 'Assess the effects of the substitution, then send it for decision.' : 'Complete the comparison and send it for decision.', returned: 'Correct the submittal and send it again.', review: deciding ? 'Decide whether this model may be used.' : 'Waiting for the technical decision.', approved: 'This exact model may be ordered, produced and fitted.', refused: 'This model was refused. It may not be used.', replaced: 'An approved substitute replaced this model.' }[s.state] ?? '';
  const failed = s.compliance.filter((c) => c.result === 'exception').length, unclear = s.compliance.filter((c) => c.result !== 'complies' && c.result !== 'exception').length;
  // what speaks against an approval stands beside the decision, not further down the page
  const against = [failed ? `${failed} of ${s.compliance.length} ${s.compliance.length === 1 ? 'requirement' : 'requirements'} not met` : null, unclear ? `${unclear} of ${s.compliance.length} unclear` : null, waiting ? `${waiting} ${waiting === 1 ? 'effect of the substitution is' : 'effects of the substitution are'} not assessed` : null].filter(Boolean).join(', ');
  const waitingOn = review?.request.state === 'open' ? [...new Set(review.gates.filter((g) => g.state === 'pending' || g.state === 'held').map((g) => g.waiting_on).filter(Boolean))].join(', ') : '';
  const settled = ['approved', 'refused', 'replaced'].includes(s.state);
  const outcome = (c: (typeof s.compliance)[number]) => <span className={`font-semibold ${c.result === 'complies' ? 'text-ok' : c.result === 'exception' ? 'text-danger' : 'text-warn'}`}>{RESULTS[c.result]}</span>;
  const earlier = (requirement: string) => s.replaces?.compliance.find((o) => o.requirement === requirement)?.offered ?? 'Not compared';
  return (
    <>
      <div>
        <PageHeader back={{ href: `/projects/${d.project.id}/engineering?view=materials`, label: 'Materials' }} kicker={<><span className="num">{s.ref}</span> · {s.title}</>} title={`${s.manufacturer} ${s.model}`} state={<StateBadge kind="submittal" state={s.state} />} />
        {s.conditions ? <Notice tone="gold" title="Approved with conditions">{s.conditions}</Notice> : null}
        {s.decision_note && s.state !== 'approved' ? <Notice tone="warn" title={`${s.decided_by_name ?? 'The reviewer'} wrote`}>{s.decision_note}</Notice> : null}
      </div>
      <RecordStep text={next} holder={editable ? s.created_by_name : waitingOn || null} idle={settled} mine={deciding || (editable && can.member)} ring={deciding}>
        {deciding ? <Button asChild><a href="#decision">Go to the decision</a></Button> : null}
        {editable && can.member ? <>
          {waiting && s.compliance.length ? <Button asChild><a href="#effects">Go to the effects</a></Button> : null}
          <Action label="Send for decision" variant={waiting && s.compliance.length ? 'secondary' : 'primary'} operation="submittal.submit" base={{ submittal_id: s.id }} confirm="The comparison and data sheet are fixed while the technical authority decides." disabledReason={!s.compliance.length ? 'Compare the model with each requirement first.' : waiting ? 'Assess every effect of the substitution first.' : null} />
          <Action label="Edit" operation="submittal.save" base={{ submittal_id: s.id }} fields={submittalFields(d.project.id, d.packages, choices.requirements, s)} />
        </> : null}
      </RecordStep>
      <Split side={<>
        <Section title="Details">
          <Facts items={[
            ['Project', <ProjectLink key="p" project={d.project} />], ['Work package', s.package], ['Specified', s.specification], ['Requirement', s.requirement], ['Quantity', s.quantity !== null ? `${fmtNumber(s.quantity)} ${s.unit ?? ''}` : null],
            ['Data sheet', s.data ? <DocRef key="d" doc={s.data} files /> : 'None'], ['Sample', [s.sample_ref, s.sample_holder, s.sample_result].filter(Boolean).join(' · ')],
            ['Substitute for', s.replaces ? <Link key="r" className={LINK} href={`/engineering/submittals/${s.replaces.id}`}>{s.replaces.ref} {s.replaces.manufacturer} {s.replaces.model}</Link> : null],
            ['Substitute', s.replaced_by ? <Link key="b" className={LINK} href={`/engineering/submittals/${s.replaced_by.id}`}>{s.replaced_by.ref} {s.replaced_by.model}</Link> : null],
            ['Decided', s.decided_at ? `${s.decided_by_name}, ${fmtDateTime(s.decided_at)}` : null],
          ]} />
          {s.state === 'approved' && can.member ? <div className="border-t border-rule px-4 py-3"><Action label="Propose a substitute" size="sm" operation="submittal.save" base={{ project_id: d.project.id, replaces_id: s.id }} redirectTo="/engineering/submittals/{submittal_id}" description="This model stays in force until the substitute is approved. Everything that relies on it is listed for assessment." fields={submittalFields(d.project.id, d.packages, choices.requirements, { ...s, manufacturer: '', model: '', data: null, sample_ref: null, sample_holder: null, sample_result: null, compliance: s.compliance.map((c) => ({ requirement: c.requirement, offered: '', result: '' })) })} /></div> : null}
        </Section>
        <Section title="History" count={d.history.length}><History events={d.history} /></Section>
      </>}>
        {review ? (
          <Section id="decision" title="Decision">
            {against && review.request.state === 'open' ? <Row className="flex flex-wrap items-center justify-between gap-x-4 bg-danger-soft"><p className="font-semibold text-danger">{against}.</p><a href="#comparison" className={LINK}>Read the comparison</a></Row> : null}
            <GateList approval={review} />
          </Section>
        ) : null}
        <Section id="comparison" title="Comparison" count={s.compliance.length}>
          {s.compliance.length ? <>
            <ul className="sm:hidden print:hidden">
              {s.compliance.map((c, i) => (
                <Row as="li" key={i}>
                  <p>{outcome(c)}</p>
                  {c.exception ? <p>{c.exception}</p> : null}
                  <p className="mt-1 font-semibold">{c.requirement}</p>
                  <p><span className="text-muted">Offered: </span>{c.offered}</p>
                  {s.replaces ? <p className="text-muted">{s.replaces.model}: {earlier(c.requirement)}</p> : null}
                </Row>
              ))}
            </ul>
            <div className="hidden sm:block print:block"><Table label="Comparison" minWidth="30rem" head={<><Th>Required</Th>{s.replaces ? <Th>{s.replaces.model}</Th> : null}<Th>Offered</Th><Th>Result</Th></>}>
              {s.compliance.map((c, i) => (
                <Tr key={i}><Td>{c.requirement}</Td>{s.replaces ? <Td className="text-muted">{earlier(c.requirement)}</Td> : null}<Td>{c.offered}</Td>
                  <Td>{outcome(c)}{c.exception ? <span className="block">{c.exception}</span> : null}</Td></Tr>
              ))}
            </Table></div>
          </> : <Empty>The model has not been compared with the requirements yet.</Empty>}
        </Section>
        {d.impacts.length ? <Section id="effects" title="Effects of the substitution" count={d.impacts.length}><Impacts items={d.impacts} can={can} /></Section> : null}
        {can.member && editable && s.replaces ? <div><Action label="Add an effect that is not listed" size="sm" operation="impact.add" base={{ cause_kind: 'submittal', cause_id: s.id }} fields={[{ name: 'label', label: 'What else is touched', required: true, help: 'For example cable sizes, pump base or spare parts.' }]} /></div> : null}
        <Section title="Fitted at" count={d.installed.length}>
          {d.installed.length ? d.installed.map((x, i) => <Row key={i}><Link className={LINK} href={`/engineering/fronts/${x.front_id}#points`}><span className="num">{x.position}</span>, {x.location}</Link>{x.serial ? <span className="num text-muted"> · serial {x.serial}</span> : null} <StateBadge kind="position" state={x.state} /></Row>) : <Empty>No unit of this model is recorded as fitted.</Empty>}
        </Section>
        {s.state === 'approved' || d.life.length ? <Section title="Operating life" count={d.life.length}><LifeList items={d.life} projectId={d.project.id} can={can} today={todayInCompanyTz()} submittalId={s.state === 'approved' ? s.id : undefined} /></Section> : null}
      </Split>
    </>
  );
}
