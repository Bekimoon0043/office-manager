import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDate, fmtDateTime, todayInCompanyTz } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { BUCKETS, METHODS, unitName, type ChangeDetail } from '@/lib/stock';
import { Action } from '@/components/action';
import { GateList, History } from '@/components/decision';
import { DocRef, LINK, text } from '@/components/engineering/shared';
import { choices, day, isId, paper, qty, UnitRow } from '@/components/stock/shared';
import { Facts, PageHeader, Section, Split, StateBadge } from '@/components/ui/display';
import { StepPanel } from '@/components/buying/steps';

export const metadata = { title: 'Stock correction' };

export default async function ChangePage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = isId(id) ? await read<ChangeDetail | null>('get_stock_change', { p_id: id }) : null;
  if (!d) notFound();
  const { change: c, unit: u, review, can } = d;
  const fix = c.kind === 'adjustment';
  const items = can.release ? await choices('items') : [];
  const step = c.state === 'review' ? (fix ? 'A reviewer and finance decide. The records are unchanged until both agree.' : 'Management and finance decide. Nothing leaves until both agree.') : c.state === 'approved' ? can.release ? 'Release the goods and attach the proof.' : 'Approved. The custodian releases the goods and attaches the proof.' : c.state === 'returned' ? 'It was not approved. The records are unchanged.' : fix ? 'The records were corrected.' : 'The goods were released.';
  return (
    <>
      <PageHeader back={{ href: '/stock', label: 'Stock and assets' }} kicker={<><span className="num">{c.ref}</span> · {fix ? 'Correction' : 'Disposal'}</>} title={`${c.item}, ${fix && c.quantity > 0 ? '+' : ''}${qty(c.quantity, c.unit)}`} state={<StateBadge kind="stock_change" state={c.state} />} />
      <StepPanel text={step} reviews={[review]} decide={fix ? 'Decide on this correction. The records are unchanged until then.' : 'Decide on this disposal. Nothing leaves before that.'} wait={step} idle={!['review', 'approved'].includes(c.state)} mine={can.release}>
        {can.release ? <Action label="Record the release" variant="primary" operation="disposal.release" base={{ disposal_id: c.id }} fields={[text('recipient', 'Who took it', '', { required: true }), day('released_on', 'Date', todayInCompanyTz()), paper('Proof of sale, handover or destruction', { required: true }), text('proceeds_ref', 'Receipt reference', '', { help: 'If money was received.' }), { name: 'recovered', label: 'Parts kept from it', type: 'rows', help: 'Each part becomes separate stock and waits for inspection.', columns: [{ name: 'item_id', label: 'Item', options: items, optional: true }, { name: 'quantity', label: 'Quantity', optional: true }, { name: 'serial', label: 'Serial number', optional: true }] }]} /> : null}
      </StepPanel>
      <Split side={
        <Section title="History" count={d.history.length}><History events={d.history} /></Section>
      }>
        {review ? <Section id="decision" title={review.request.state === 'open' ? 'To decide' : 'Last decision'} className="mb-5"><GateList approval={review} /></Section> : null}
        <Section title="Details" className="mb-5"><Facts items={[
          ['Goods', u ? <Link key="u" className={LINK} href={`/stock/units/${u.id}`}>{unitName(u)} ({u.ref})</Link> : null], ['Place', c.place], ['Balance', BUCKETS[c.bucket]], ['How', c.method ? METHODS[c.method] : null], ['Cause', c.cause], ['To prevent it', c.corrective], ['Reason', c.reason], ['Condition', c.condition],
          ['Count', c.count ? <Link key="c" className={LINK} href={`/stock/counts/${c.count.id}`}>{c.count.ref}</Link> : null], ['First and second count', c.count ? <span key="n" className="num">{qty(c.count.first)} and {qty(c.count.second)}</span> : null], ['Discrepancy', c.case ? <Link key="q" className={LINK} href={`/stock/cases/${c.case.id}`}>{c.case.ref} {c.case.title}</Link> : null],
          ['Submitted', `${c.created_by_name}, ${fmtDateTime(c.created_at)}`], ['Evidence', c.document ? <DocRef key="d" doc={c.document} files /> : null], ['Released', c.released_on ? `${fmtDate(c.released_on)} to ${c.recipient}, by ${c.released_by_name}` : null], ['Proof', c.proof ? <DocRef key="p" doc={c.proof} files /> : null], ['Receipt reference', c.proceeds_ref],
        ]} /></Section>
        {c.recovered?.length ? <Section title="Parts kept" count={c.recovered.length} className="mb-5">{c.recovered.map((x) => <UnitRow key={x.id} x={x} />)}</Section> : null}
      </Split>
    </>
  );
}
