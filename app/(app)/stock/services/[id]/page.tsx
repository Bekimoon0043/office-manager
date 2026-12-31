import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDate, fmtDateTime } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { SERVICE_KINDS, unitName, type ServiceDetail } from '@/lib/stock';
import { Action } from '@/components/action';
import { History } from '@/components/decision';
import { LINK, note, pick, text } from '@/components/engineering/shared';
import { choices, day, isId, IssueRow, paper, placeText } from '@/components/stock/shared';
import { Badge, Facts, PageHeader, Section, Split, StateBadge } from '@/components/ui/display';
import { StepPanel } from '@/components/buying/steps';
import { Journey } from '@/components/buying/journey';

export const metadata = { title: 'Service' };

export default async function ServicePage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = isId(id) ? await read<ServiceDetail | null>('get_stock_service', { p_id: id }) : null;
  if (!d) notFound();
  const { service: s, can } = d;
  const base = { service_id: s.id };
  const mine = await (can.back ? choices('my_places') : Promise.resolve([]));
  const step = s.state === 'open' ? (s.kind === 'repair' && !s.review ? can.review ? 'Check the warranty and decide between repair and replacement.' : 'An engineer checks the warranty and decides between repair and replacement.' : can.send ? `Send it away or do the work here${s.due_on ? `, due ${fmtDate(s.due_on)}` : ''}.` : `${s.owner} arranges it${s.due_on ? `, due ${fmtDate(s.due_on)}` : ''}.`) : s.state === 'away' ? `At ${s.vendor}. Expected back ${fmtDate(s.expected_on)}.` : s.state === 'back' ? can.verify ? 'Test it before anyone uses it.' : 'An engineer or reviewer tests it before anyone uses it.' : s.state === 'cancelled' ? 'This was cancelled.' : s.review === 'replace' ? 'It is not worth repairing. Ask to dispose of it from the unit.' : 'Tested and settled.';
  return (
    <>
      <PageHeader back={{ href: '/stock?view=services', label: 'Services' }} kicker={<><span className="num">{s.ref}</span> · {SERVICE_KINDS[s.kind]}</>} title={`${unitName(s)}: ${s.symptom}`} state={<><StateBadge kind="stock_service" state={s.state} />{s.late ? <Badge tone="danger">Late</Badge> : null}</>} />
      <Journey kind="stock_service" state={s.state} history={d.history} />
      <StepPanel text={step} idle={!['open', 'away', 'back'].includes(s.state) && s.review !== 'replace'} mine={can.review || can.verify || (can.back && s.state === 'away') || (s.state === 'open' && can.send)}>
        {can.review ? <Action label="Decide" variant="primary" operation="service.review" base={base} description={d.warranties.length ? `Warranty on record: ${d.warranties.map((w) => `${w.title}${w.next_on ? ` until ${fmtDate(w.next_on)}` : ''}`).join('; ')}.` : 'No warranty is on record.'} fields={[pick('review', 'What to do', [{ value: 'repair', label: 'Repair it' }, { value: 'replace', label: 'Replace it. It is not worth repairing' }], { required: true }), text('warranty', 'Is it under warranty?', '', { required: true }), note('Reason', false, 'note', 'Needed for a replacement.')]} /> : null}
        {can.send ? <Action label="Send it away" variant={can.review ? 'secondary' : 'primary'} operation="service.send" base={base} fields={[text('vendor', 'Workshop or laboratory', s.vendor, { required: true }), day('expected_on', 'Back by', '', { required: true })]} /> : null}
        {can.back ? <Action label={s.state === 'away' ? 'It is back' : 'The work was done here'} variant={s.state === 'away' || (can.send && !can.review) ? 'primary' : 'secondary'} operation="service.back" base={base} description="It stays on hold until it is tested." fields={[note('What was done', true, 'work_done'), pick('location_id', 'Where it is now', mine, { required: true, defaultValue: s.location_id }), text('fee_reference', 'Invoice reference', '')]} /> : null}
        {can.verify ? <>
          <Action label="Test passed" variant="primary" operation="service.verify" base={{ ...base, outcome: 'pass' }} fields={[note('Test result', true, 'test_result'), ...(s.kind === 'calibration' ? [day('calibrated_until', 'Calibration valid until', '', { required: true })] : []), paper('Test record or certificate', { required: true })]} />
          <Action label="Test failed" variant="primary" operation="service.verify" base={{ ...base, outcome: 'fail' }} description="It goes back to be repaired again and stays on hold." fields={[note('Test result', true, 'test_result'), paper('Test record')]} />
        </> : null}
        {can.cancel ? <Action label="Cancel" operation="service.cancel" base={base} fields={[note('Reason', true, 'reason')]} /> : null}
      </StepPanel>
      <Split side={
        <Section title="History" count={d.history.length}><History events={d.history} /></Section>
      }>
        <Section title="Details" className="mb-5"><Facts items={[['Unit', <Link key="u" className={LINK} href={`/stock/units/${s.batch_id}`}>{unitName(s)} ({s.batch_ref})</Link>], ['Where it is', d.places.map(placeText).join('; ')], ['Requested by', `${s.requested_by_name}, ${fmtDateTime(s.created_at)}`], ['Arranged by', s.owner], ['Decision', s.review ? `${s.review === 'repair' ? 'Repair' : 'Replace'}, ${s.reviewed_by_name}` : null], ['Warranty and reason', s.review_note], ['Workshop', s.vendor], ['Work done', s.work_done], ['Invoice reference', s.fee_reference], ['Test result', s.test_result], ['Tested by', s.verified_by_name], ['Closed', fmtDateTime(s.closed_at)]]} /></Section>
        {d.parts.length ? <Section title="Spare parts used" count={d.parts.length} className="mb-5">{d.parts.map((k) => (k.readable ? <IssueRow key={k.id} x={k} /> : <p key={k.id} className="border-b border-rule px-4 py-2 text-sm">{unitName(k)}</p>))}</Section> : null}
      </Split>
    </>
  );
}
