import type { Metadata } from 'next';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDate, fmtDateTime, fmtMoney, fmtNumber, todayInCompanyTz } from '@/lib/format';
import { read } from '@/lib/core/queries';
import type { EstateUnit, Hold } from '@/lib/growth/types';
import { BUILD, BUILD_NEXT, options } from '@/lib/growth/words';
import { UnitForm, unitName } from '@/components/growth/estate';
import { Buttons, Do, RequestLink, file, many } from '@/components/growth/shared';
import { days, moment, person } from '@/components/contracts/shared';
import { History } from '@/components/decision';
import { DocRef, LINK, note, pick, text } from '@/components/engineering/shared';
import { List, day, isId, number } from '@/components/stock/shared';
import { Badge, Empty, Facts, NextStep, PageHeader, Row, Section, Split, StateBadge } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Unit' };

export default async function UnitPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const u = isId(id) ? await read<EstateUnit | null>('get_estate_unit', { p_id: id }) : null;
  if (!u) notFound();
  const { can } = u, base = { unit_id: u.id }, project = u.project.id, now = u.holds.find((h) => ['held', 'allocated'].includes(h.state)), asked = u.holds.find((h) => h.state === 'asked'), change = u.changes.find((c) => ['asked', 'review', 'approved'].includes(c.state)), late = now?.payments?.find((p) => p.state === 'review'), dueNow = now?.payments?.find((p) => p.state === 'due' && p.due_on < todayInCompanyTz());
  const steps = (BUILD_NEXT[u.build_state] ?? []).filter((s) => (['inspected', 'accepted'].includes(s) ? can.inspect : can.build)), shared = u.kind === 'shared';
  return (
    <>
      <PageHeader back={{ href: '/estate', label: 'Building units' }} kicker={<><span className="num">{u.ref}</span> · {shared ? 'Shared area' : 'Unit'}</>} title={`${unitName(u)}${u.label ? `, ${u.label}` : ''}`} state={<>{shared ? null : <StateBadge kind="es_sale" state={u.sale_state} />}<StateBadge kind="es_build" state={u.build_state} /></>} actions={<>
        {can.change ? <Do op="estate.change" kit="change" base={base} label="Ask for a change" title="Ask for a change" description="An engineer reviews the design, cost and time. The drawing changes only after the decision." fields={[note('What should change', true, 'request'), note('Structure and services it touches', true, 'services'), many('package_ids', 'Work packages', u.packages)]} /> : null}
        {can.manage && !shared && ['available', 'unavailable'].includes(u.sale_state) ? <Do op="estate.offer" base={{ ...base, available: u.sale_state !== 'available' }} label={u.sale_state === 'available' ? 'Take off sale' : 'Make available'} title={u.sale_state === 'available' ? 'Take off sale' : 'Make available'} fields={[note('Why', true, 'reason')]} /> : null}
        {can.edit ? <UnitForm documents={u.documents} u={u} /> : null}</>} />
      {late ? <NextStep mine={can.settle_late} holder={can.settle_late ? null : 'Finance'} text={`${late.title} arrived after the hold was over. Finance settles it.`} />
        : asked ? <NextStep text={`A hold for ${asked.purchaser} waits for a decision.`}><RequestLink id={asked.request_id} /></NextStep>
        : change ? <NextStep mine={change.state === 'asked' ? can.price : change.state === 'approved' ? can.issue : false} text={change.state === 'asked' ? 'A change must be reviewed by an engineer.' : change.state === 'approved' ? 'A change is approved. Issue the changed drawing.' : 'A change waits for a decision.'}><a className={LINK} href="#changes">Open the change</a></NextStep>
        : dueNow ? <NextStep mine={can.pay} holder={can.pay ? null : 'Accounts'} text={`${dueNow.title} was due on ${fmtDate(dueNow.due_on)}.`} />
        : now?.state === 'held' ? <NextStep mine={can.manage} text={`Held for ${now.purchaser} until ${fmtDateTime(now.ends_at)}.`} holder={can.manage ? null : 'management'} />
        : can.handover && (shared || u.sale_state === 'allocated') ? <NextStep mine text="The unit is accepted. Hand it over." />
        : <NextStep idle text={u.build_state === 'handed_over' ? 'Handed over.' : u.sale_state === 'available' ? 'Available. Nobody holds it.' : `${BUILD[u.build_state]}.`}>{can.hold ? <Do op="estate.hold" kit="hold" base={base} variant="primary" label="Ask for a hold" title="Hold the unit" description="The named manager decides. The hold ends by itself at the time shown." fields={[text('purchaser', 'Purchaser', '', { required: true }), text('contact', 'Contact'), note('Terms', true, 'terms'), moment('ends_at', 'Held until'), pick('manager_id', 'Manager who decides', u.managers, { required: true })]} /> : null}</NextStep>}
      <Split sideLabel="This unit" side={<>
        <Section title="Details"><Facts items={[['Project', u.project.open ? <Link key="p" className={LINK} href={`/projects/${project}`}>{u.project.name}</Link> : u.project.name], ['Floor', u.floor], ['Area', u.area !== null ? `${fmtNumber(u.area)} m²` : null], ['Measured', u.area_basis], ['Shared by', u.shared_with], ['Drawing', <DocRef key="d" doc={u.drawing} />]]} /></Section>
        <Section title="States over time">{u.tracks.length ? u.tracks.map((t) => <Row key={t.id}><p className="flex flex-wrap items-center gap-2"><span className="text-muted">{t.track === 'construction' ? 'Construction' : t.track === 'identity' ? 'Name' : 'Sale'}</span>{t.track === 'identity' ? <span className="num font-semibold">{t.to_state}</span> : <StateBadge kind={t.track === 'construction' ? 'es_build' : 'es_sale'} state={t.to_state} />}</p><p>{t.reason}</p><p className="num text-muted">{t.by_name}, {fmtDateTime(t.at)}</p><DocRef doc={t.document} /></Row>) : <Empty>Nothing has changed yet.</Empty>}</Section>
        <Section title="History"><History events={u.history} /></Section></>}>
        <Section title="Construction" action={steps.length ? <Do op="estate.build" size="sm" base={base} label="Record the next step" title="Next step of the construction" fields={[pick('state', 'New state', options(BUILD, steps), { required: true, defaultValue: steps.length === 1 ? steps[0] : '' }), note('What was found', true, 'reason'), file('document_id', 'Evidence', { project, help: 'Required for an inspection and for acceptance.' })]} /> : null}>
          <Row><p>Now: <strong>{BUILD[u.build_state]}</strong>. Construction and sale are recorded separately: a sold unit is not a finished unit.</p></Row></Section>
        {shared ? null : <Section title="Holds and agreement" count={u.holds.length}><List rows={u.holds} keep={4} empty="Nobody has held this unit.">{(h) => <HoldRow key={h.id} h={h} u={u} />}</List></Section>}
        <Section id="changes" title="Changes" count={u.changes.length}><List rows={u.changes} empty="No change was asked for.">{(c) => <div key={c.id} id={c.id}><Row emphasis={['asked', 'approved'].includes(c.state)}>
          <div className="flex flex-wrap justify-between gap-2"><p className="font-semibold">{c.request}</p><StateBadge kind="es_change" state={c.state} /></div><p>Touches: {c.services}</p><p className="num text-muted">{[c.ref, c.requested_by_name, fmtDate(c.requested_at), c.packages.join(', '), c.cost !== null ? fmtMoney(c.cost, c.currency) : null, c.days !== null ? days(c.days) : null].filter(Boolean).join(' · ')}</p>{c.review_note ? <p>Review: {c.review_note}</p> : null}{c.decision_note ? <p>Decision: {c.decision_note}</p> : null}{c.after ? <p className="num text-muted">Drawing {c.before} became {c.after}</p> : null}<RequestLink id={c.state === 'review' ? c.request_id : null} />
          <Buttons>{c.state === 'asked' && can.price ? <Do op="estate.change" size="sm" variant="primary" base={{ change_id: c.id }} label="Review it" title="Review the change" fields={[note('Design, services and work already done', true, 'review_note'), number('cost', 'Cost'), text('currency', 'Currency', 'ETB', { required: true }), number('days', 'Extra days', 0), many('package_ids', 'Affected work packages', u.packages, { required: c.package_ids.length === 0, defaultValue: c.package_ids })]} /> : null}
            {c.state === 'approved' && can.issue ? <Do op="estate.change" size="sm" variant="primary" base={{ change_id: c.id }} label="Issue the drawing" title="Issue the changed drawing" fields={[pick('drawing_id', 'Changed drawing', u.documents, { required: true, help: 'File the new revision first.' })]} /> : null}</Buttons></Row></div>}</List></Section>
        <Section title="Handover" action={can.handover && !u.handover ? <Do op="estate.handover" kit="handover" size="sm" variant="primary" base={base} label="Hand it over" title="Hand the unit over" disabledReason={!shared && u.sale_state !== 'allocated' ? 'The unit is not allocated under an agreement.' : change ? 'A change is still open.' : null} fields={[day('inspected_on', 'Inspected together on', undefined, { required: true }), note('Open defects', true, 'defects'), note('Keys', true, 'keys'), note('Equipment', true, 'equipment'), note('Manuals and guarantees', true, 'manuals'), person('aftercare_id', 'Who answers questions later'), text('received_by', 'Received by', '', { required: true }), day('handed_on', 'Handed over on', todayInCompanyTz(), { required: true }), file('document_id', 'Signed handover', { project, required: true })]} /> : null}>
          {u.handover ? <Facts items={[['Inspected', fmtDate(u.handover.inspected_on)], ['Open defects', u.handover.defects], ['Keys', u.handover.keys], ['Equipment', u.handover.equipment], ['Manuals', u.handover.manuals], ['Answers questions', u.handover.aftercare_name], ['Received by', u.handover.received_by], ['Handed over', fmtDate(u.handover.handed_on)], ['Signed record', <DocRef key="d" doc={u.handover.document} />]]} /> : <Empty>Not handed over yet.</Empty>}</Section>
      </Split>
    </>
  );
}

function HoldRow({ h, u }: { h: Hold; u: EstateUnit }) {
  const { can } = u, live = ['held', 'allocated'].includes(h.state), project = u.project.id;
  return (
    <div id={h.id}><Row emphasis={h.state === 'held'}>
      <div className="flex flex-wrap justify-between gap-2"><p className="font-semibold">{h.purchaser}</p><StateBadge kind="es_hold" state={h.state} /></div>
      <p className="num text-muted">{[h.ref, h.contact, h.ends_at ? `until ${fmtDateTime(h.ends_at)}` : null, h.agreement_ref ? `agreement ${h.agreement_ref}` : null, `asked by ${h.requested_by_name}`, h.decided_by_name ? `decided by ${h.decided_by_name}` : null].filter(Boolean).join(' · ')}</p><p>{h.terms}</p>{h.end_reason ? <p>{h.end_reason}</p> : null}<DocRef doc={h.document} /><RequestLink id={h.state === 'asked' ? h.request_id : null} />
      {h.payments?.length ? <ul className="mt-2 divide-y divide-rule rounded-md border border-rule">{h.payments.map((p) => <li key={p.id} className="px-3 py-2"><div className="flex flex-wrap justify-between gap-2"><span className="font-medium">{p.title}: <span className="num">{fmtMoney(p.amount, p.currency)}</span></span><StateBadge kind="es_payment" state={p.state} /></div><p className="num text-muted">{p.due_event}, due {fmtDate(p.due_on)}{p.received_on ? `. ${fmtMoney(p.received, p.currency)} on ${fmtDate(p.received_on)}, ${p.receipt_ref}, checked by ${p.verified_by_name}` : ''}</p>{p.review_note ? <p>{p.review_note}</p> : null}
        <Buttons>{p.state === 'due' && can.pay ? <Do op="estate.payment" size="sm" base={{ payment_id: p.id }} label="Record the receipt" title={p.title} description="Compare the bank record first. The money itself is not moved here." fields={[number('received', 'Amount', p.amount), day('received_on', 'Received on', undefined, { required: true }), text('receipt_ref', 'Bank reference', '', { required: true })]} /> : null}{p.state === 'review' && can.settle_late ? <Do op="estate.payment" size="sm" variant="primary" base={{ payment_id: p.id }} label="Settle" title="Settle the late payment" fields={[note('What happens to the money', true, 'review_note')]} /> : null}</Buttons></li>)}</ul> : null}
      {live ? <Buttons>
        {h.state === 'held' && can.manage ? <Do op="estate.settle" size="sm" variant="primary" base={{ hold_id: h.id, outcome: 'allocate' }} label="Allocate" title={`Allocate to ${h.purchaser}`} fields={[text('agreement_ref', 'Reference of the agreement', '', { required: true }), file('document_id', 'Signed agreement', { project, required: true }), note('Reason', true, 'reason')]} /> : null}
        {can.manage && u.build_state !== 'handed_over' ? <Do op="estate.settle" size="sm" base={{ hold_id: h.id, outcome: 'release' }} label="Release" title="Release the unit" fields={[note('Why', true, 'reason'), file('document_id', 'Record of the ending', { project, required: h.state === 'allocated' })]} /> : null}
        {can.pay ? <Do op="estate.payment" size="sm" base={{ hold_id: h.id }} label="Add a payment to the plan" title="Payment in the plan" fields={[text('title', 'Payment', '', { required: true }), text('due_event', 'Due when', '', { required: true }), day('due_on', 'Due on', undefined, { required: true }), number('amount', 'Amount'), text('currency', 'Currency', 'ETB', { required: true })]} /> : null}</Buttons> : null}
      {h.payments === null && live ? <Badge>Payments are visible to Finance and management</Badge> : null}
    </Row></div>
  );
}
