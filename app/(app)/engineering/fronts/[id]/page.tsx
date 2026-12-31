import Link from 'next/link';
import { notFound } from 'next/navigation';
import { projectChoices } from '@/lib/data';
import { fmtDate, fmtNumber, todayInCompanyTz } from '@/lib/format';
import { read } from '@/lib/core/queries';
import type { FrontDetail } from '@/lib/engineering';
import { RecordStep } from '@/components/engineering/record';
import { Expandable } from '@/components/motion/expandable';
import { Action } from '@/components/action';
import { History } from '@/components/decision';
import { Blockers, DocRef, InspectionRow, LINK, note, pick, ReportDefect, RequestInspection, text, upload } from '@/components/engineering/shared';
import { frontFields } from '@/components/engineering/work';
import { choices as stockChoices } from '@/components/stock/shared';
import { ProjectLink } from '@/components/project-link';
import { Badge, Empty, Facts, PageHeader, Row, Section, Split, StateBadge } from '@/components/ui/display';

import { Button } from '@/components/ui/button';

export const metadata = { title: 'Work front' };

export default async function FrontPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = /^[0-9a-f-]{36}$/i.test(id) ? await read<FrontDetail | null>('get_work_front', { p_id: id }) : null;
  if (!d) notFound();
  const { front: f, can, points, measure: w } = d;
  const [choices, given] = await Promise.all([projectChoices(d.project.id), stockChoices('installable', d.project.id)]);
  const base = { front_id: f.id };
  const isOpen = f.state === 'open';
  const lead = f.lead_id === can.me;
  const opt = (list: typeof points) => list.map((n) => ({ value: n.id, label: n.code }));
  const toFit = points.filter((n) => n.state === 'open' || n.state === 'failed');
  const toVerify = points.filter((n) => n.state === 'reported' && n.recorded_by_id !== can.me);
  const fitted = points.filter((n) => ['reported', 'verified', 'failed'].includes(n.state));
  const mayVerify = (can.manager || can.checker) && toVerify.length > 0;
  const waitsForMe = d.checks.some((c) => c.state === 'open' && c.owner_id === can.me);
  const mineFit = isOpen && lead && !d.blockers.length && toFit.length > 0;
  const mayFit = isOpen && can.member && !d.blockers.length && toFit.length > 0;
  const step = !isOpen ? 'This work front is closed.' : waitsForMe ? 'Confirm the conditions that wait for you.' : d.blockers.length ? 'Work cannot start here yet.' : mayVerify ? `Verify ${toVerify.length} fitted ${toVerify.length === 1 ? 'position' : 'positions'}.` : toFit.length ? mineFit ? 'Record each position as it is fitted.' : 'Ready. Record each position as it is fitted.' : points.length ? 'Every position has been fitted.' : 'Ready to work.';
  // the panel holds the step it names; recording more positions waits below while something else comes first
  const other = waitsForMe || mayVerify;
  const fit = mayFit ? <Action label="Record fitted positions" variant={other ? 'secondary' : 'primary'} size={other ? 'sm' : undefined} operation="install.record" base={base} description="Fitted is not accepted. Someone else verifies it." fields={[
          { name: 'point_ids', label: 'Positions', type: 'multiselect', required: true, options: opt(toFit) }, pick('lot_id', 'Workshop lot the units came from', d.lots), ...(given.length ? [pick('stock_issue_id', 'Or goods given out by the store', given, { help: 'Use one or the other. The store balance changes when the position is verified.' })] : []), text('serials', 'Serial numbers, one per line, in the order of the positions', '', { type: 'lines' }), text('installed_on', 'Fitted on', todayInCompanyTz(), { type: 'date', required: true }), text('crew', 'Crew', f.crew), upload(d.project.id, 'document_id', 'Photo', 'FILE.A42'), note('Note', false),
        ]} /> : null;
  return (
    <>
      <div><PageHeader back={{ href: `/projects/${d.project.id}/engineering?view=work`, label: 'Installation' }} kicker={<><span className="num">{f.ref}</span> · {f.package}</>} title={`${f.name}, ${f.location}`} state={!isOpen ? <Badge>Closed</Badge> : d.blockers.length ? <Badge tone="danger">Not ready</Badge> : <Badge tone="ok">Ready</Badge>} /></div>
      <RecordStep text={step} holder={mayVerify ? null : f.lead_name} idle={!isOpen || (!waitsForMe && !d.blockers.length && !mayVerify && !toFit.length)} mine={isOpen && (waitsForMe || mayVerify || mineFit)}>
        {isOpen && waitsForMe ? <Button asChild><a href="#conditions">Go to the conditions</a></Button> : null}
        {other ? null : fit}
        {mayVerify ? <>
          <Action label="Verify" variant={waitsForMe ? 'secondary' : 'primary'} operation="install.verify" base={{ ...base, outcome: 'accept' }} title="Verify fitted positions" fields={[{ name: 'point_ids', label: 'Positions that are correct', type: 'multiselect', required: true, options: opt(toVerify) }, note('Note', false)]} />
          <Action label="Refuse" operation="install.verify" base={{ ...base, outcome: 'fail' }} title="Refuse fitted positions" fields={[{ name: 'point_ids', label: 'Positions that are wrong', type: 'multiselect', required: true, options: opt(toVerify) }, note('What is wrong')]} />
        </> : null}
      </RecordStep>
      <Split side={<>
        <Section title="Details">
          <Facts items={[['Project', <ProjectLink key="p" project={d.project} />], ['Activity', f.activity], ['Crew lead', f.lead_name], ['Crew', f.crew]]} />
          {can.manager ? <div className="flex flex-wrap gap-2 px-4 py-3">{isOpen ? <Action label="Edit" size="sm" operation="front.save" base={base} fields={frontFields(choices.documents, d.activities, null, d)} /> : null}<Action label={isOpen ? 'Close' : 'Reopen'} size="sm" operation="front.close" base={{ ...base, reopen: !isOpen }} fields={[note('Reason', true, 'reason')]} title={isOpen ? 'Close this work front' : 'Reopen this work front'} /></div> : null}
        </Section>
        <Section title="History" count={d.history.length}><History events={d.history} /></Section>
      </>}>
        {isOpen && d.blockers.length ? <Section title="What must be cleared first" count={d.blockers.length}><Blockers items={d.blockers} /></Section> : null}
        <Section title="Other actions"><div className="flex flex-wrap gap-2 px-4 py-3">
          {other ? fit : null}
          <ReportDefect projectId={d.project.id} choices={choices} base={{ package_id: f.package_id }} size="sm" />
          {can.member && fitted.length && d.quality.length ? <RequestInspection checks={d.quality} base={{}} points={opt(fitted)} /> : null}
        </div></Section>
        <Section id="conditions" title="Conditions" count={d.checks.length} action={isOpen && (can.manager || lead) ? <Action label="Add a condition" size="sm" operation="front.add_check" base={base} fields={[text('title', 'What must be in place', '', { required: true, help: 'For example access, scaffold, power, materials or a safety permit.' }), { name: 'owner_id', label: 'Who confirms it', type: 'person', required: true }, text('need_by', 'Needed by', '', { type: 'date' })]} /> : null}>
          {d.checks.length ? d.checks.map((c) => (
            <Row key={c.id} className="flex flex-wrap items-center gap-3">
              <div className="min-w-0 flex-1"><p className="font-semibold">{c.title}</p><p className="text-muted">{c.owner_name}{c.need_by && c.state === 'open' ? <span className="num"> · needed by {fmtDate(c.need_by)}</span> : null}{c.note ? ` · ${c.note}` : ''}</p></div>
              {c.state === 'open' ? <Badge tone="danger">Open</Badge> : <Badge tone="ok">Confirmed</Badge>}
              {isOpen && c.state === 'open' && c.owner_id === can.me ? <Action label="Confirm" size="sm" variant="primary" operation="front.confirm_check" base={{ check_id: c.id }} title={c.title} fields={[note('What you checked')]} /> : null}
              {isOpen && c.state !== 'open' && (c.owner_id === can.me || can.manager) ? <Action label="No longer in place" size="sm" operation="front.confirm_check" base={{ check_id: c.id, withdraw: true }} title={c.title} fields={[note('What changed')]} /> : null}
            </Row>
          )) : <Empty>No separate condition is listed.</Empty>}
        </Section>
        <Section title="Drawings and methods" count={d.documents.length}>
          {d.documents.length ? d.documents.map((x) => <Row key={x.id}><p><DocRef doc={x} /></p>{x.issue ? <p className="num text-ok">Issued for installation: {x.issue.ref}, {x.issue.label}, {fmtDate(x.issue.issued_at)}{x.issue.zone ? `, ${x.issue.zone}` : ''}</p> : <p className="font-semibold text-danger">Not issued for installation at this place. Do not build from it.</p>}</Row>) : <Empty>No drawing or method is linked.</Empty>}
        </Section>
        <Section id="points" title="Positions" count={points.length} className="scroll-mt-20" action={isOpen && can.manager ? <Action label="Add positions" size="sm" operation="front.add_points" base={base} description="The number of positions cannot pass the approved quantity of the package." fields={[text('item', 'What is fitted there', '', { required: true }), text('prefix', 'Position prefix', '', { required: true, help: 'N- makes N-1, N-2 and so on.' }), text('count', 'How many', '', { type: 'number', required: true }), text('first_number', 'First number', 1, { type: 'number' }), pick('submittal_id', 'Required model', d.submittals)]} /> : null}>
          {points.length ? <>
            <Row className="num">{fmtNumber(w.accepted)} of {fmtNumber(w.baseline)} {w.unit} accepted in this package. That is {fmtNumber(w.points)} of its {fmtNumber(w.weight)} project points.</Row>
            {points.map((n) => (
              <Expandable
                key={n.id}
                summary={<span className="block text-sm">
                  <span className="flex flex-wrap items-center gap-2"><span className="num font-semibold">{n.code}</span><StateBadge kind="position" state={n.state} /><span className="text-muted">{n.item}</span></span>
                  {n.needs.length ? <span className="mt-1 block text-warn">Before it counts: {n.needs.map((b) => b.text).join('. ')}</span> : null}
                </span>}
                aside={n.defect ? <Link className={`${LINK} inline-flex min-h-11 items-center text-sm`} href={`/quality/defects/${n.defect.id}`}>{n.defect.ref}</Link> : undefined}
              >
                <div className="text-sm">
                  {n.installed_on ? <p className="num text-muted">{n.serial ? `Serial ${n.serial} · ` : ''}{n.lot ? `${n.lot} · ` : ''}{fmtDate(n.installed_on)} · {n.recorded_by}{n.verified_by ? `, verified by ${n.verified_by}` : ''}</p> : <p className="text-muted">Nothing is fitted here yet.</p>}
                  {n.document ? <p><DocRef doc={n.document} /></p> : null}
                  {n.removed.length ? <><p className="mt-2 font-semibold">Removed units ({n.removed.length})</p><ul>{n.removed.map((r, i) => <li key={i} className="border-t border-rule py-2"><span className="num">{fmtDate(r.removed_at)}{r.serial ? ` · serial ${r.serial}` : ''}</span>: {r.reason}. Now at {r.to}, {r.condition}. <span className="text-muted">{r.by}</span></li>)}</ul></> : null}
                  {n.installed_on && (can.manager || lead) ? <Action label="Record removal" size="sm" variant="quiet" operation="install.remove" base={{ point_id: n.id }} title={`Remove the unit at ${n.code}`} description="The position opens again and its accepted quantity is taken back. The history stays." fields={[note('Reason', true, 'reason'), text('removed_to', 'Where the unit is now', '', { required: true }), text('condition', 'Its condition', '', { required: true })]} /> : null}
                </div>
              </Expandable>
            ))}
          </> : <Empty>No position is defined. Add positions when units are fitted one by one.</Empty>}
        </Section>
        <Section title="Inspections" count={d.inspections.length}>{d.inspections.length ? d.inspections.map((i) => <InspectionRow key={i.id} x={i} />) : <Empty>No inspection of these positions.</Empty>}</Section>
      </Split>
    </>
  );
}
