import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDate, fmtDateTime } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { unitName, type TransferDetail } from '@/lib/stock';
import { Action } from '@/components/action';
import { GateList, History } from '@/components/decision';
import { DocRef, LINK, note, text } from '@/components/engineering/shared';
import { CaseRow, isId, number, paper, qty } from '@/components/stock/shared';
import { Badge, Facts, PageHeader, Section, Split, StateBadge } from '@/components/ui/display';
import { StepPanel } from '@/components/buying/steps';
import { Journey } from '@/components/buying/journey';

export const metadata = { title: 'Transfer' };

export default async function TransferPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = isId(id) ? await read<TransferDetail | null>('get_stock_transfer', { p_id: id }) : null;
  if (!d) notFound();
  const { transfer: t, can, lines, review } = d;
  const out = lines.filter((l) => l.on_the_way > 0);
  const step = t.state === 'requested' ? 'The transfer waits for a decision. Nothing moves before that.' : t.state === 'authorized' ? can.send ? 'Send the goods.' : `${t.from_keeper} sends the goods.` : t.state === 'sent' ? can.receive ? 'Count the goods on arrival and confirm them.' : `${t.to_keeper} counts the goods on arrival and confirms them.` : t.state === 'cancelled' ? 'This transfer was cancelled.' : 'Every unit is accounted for.';
  return (
    <>
      <PageHeader back={{ href: '/stock', label: 'Stock and assets' }} kicker={<span className="num">{t.ref}</span>} title={`${t.from} to ${t.to}`} state={<><StateBadge kind="stock_transfer" state={t.state} />{t.late ? <Badge tone="danger">Late</Badge> : null}</>} />
      <Journey kind="stock_transfer" state={t.state} history={d.history} />
      <StepPanel text={step} reviews={[review]} decide="Decide on this transfer. Nothing moves before that." wait={step} idle={!['requested', 'authorized', 'sent'].includes(t.state)} mine={can.send || can.receive}>
        {can.send ? <Action label="Send the goods" variant="primary" operation="transfer.send" base={{ transfer_id: t.id }} fields={[text('contact', 'Who carries them', t.contact, { required: true }), text('condition', 'Condition when they leave', '', { required: true }), { name: 'occurred_at', label: 'When they left', type: 'datetime', help: 'Leave empty for now. A date more than a day back needs the original record.' }, paper('Signed slip')]} /> : null}
        {can.receive ? <Action label="Confirm arrival" variant="primary" operation="transfer.receive" base={{ transfer_id: t.id }} description="Enter what arrived. Leave a line at zero when it did not arrive; it stays on the way and somebody looks for it." fields={[{ name: 'lines', label: 'Goods', type: 'rows', required: true, defaultRows: out.map((l) => ({ line_id: l.id, good: String(l.on_the_way), damaged: '' })), columns: [{ name: 'line_id', label: 'Goods', options: out.map((l) => ({ value: l.id, label: `${unitName(l)} (${l.ref}), ${qty(l.on_the_way, l.unit)}` })) }, { name: 'good', label: 'Arrived in good order', optional: true }, { name: 'damaged', label: 'Arrived damaged', optional: true }] }, note('Note', false, 'note', 'Needed when something is damaged.')]} /> : null}
        {can.cancel ? <Action label="Cancel" operation="transfer.cancel" base={{ transfer_id: t.id }} fields={[note('Reason', true, 'reason')]} /> : null}
      </StepPanel>
      <Split side={<>
        <Section title="Details" className="mb-5"><Facts items={[['Why', t.reason], ['From', <Link key="f" className={LINK} href={`/stock/places/${t.from_location_id}`}>{t.from}</Link>], ['To', <Link key="t" className={LINK} href={`/stock/places/${t.to_location_id}`}>{t.to}</Link>], ['Expected', fmtDate(t.expected_on)], ['Requested by', t.requested_by_name], ['Sent', t.sent_at ? `${t.sent_by_name}, ${fmtDateTime(t.sent_at)}` : null], ['Carried by', t.contact], ['Condition on leaving', t.dispatch_note], ['Slip', t.document ? <DocRef key="d" doc={t.document} files /> : null], ['Why it was cancelled', t.close_reason]]} /></Section>
        {d.cases.length ? <Section title="Discrepancies" count={d.cases.length} className="mb-5">{d.cases.map((c) => <CaseRow key={c.id} x={c} />)}</Section> : null}
        <Section title="History" count={d.history.length}><History events={d.history} /></Section>
      </>}>
        {review ? <Section id="decision" title={review.request.state === 'open' ? 'To decide' : 'Last decision'} className="mb-5"><GateList approval={review} /></Section> : null}
        <Section title="Goods" count={lines.length} className="mb-5">{lines.map((l) => (
          <div key={l.id} className="border-b border-rule px-4 py-3 text-sm">
            <div className="flex flex-wrap items-center justify-between gap-2"><p><Link className={LINK} href={`/stock/units/${l.batch_id}`}>{unitName(l)}</Link> <span className="num text-muted">{l.ref}</span></p><span className="num font-semibold">{qty(l.quantity, l.unit)}</span></div>
            {t.sent_at ? <p className="num text-muted">{[l.good ? `${qty(l.good)} arrived in good order` : null, l.damaged ? `${qty(l.damaged)} arrived damaged` : null, l.returned ? `${qty(l.returned)} came back` : null, l.written_off ? `${qty(l.written_off)} written off` : null, l.on_the_way ? `${qty(l.on_the_way)} not arrived` : null].filter(Boolean).join(' · ')}</p> : null}
            {can.recover && l.on_the_way > 0 ? <div className="mt-2"><Action label="It came back to us" size="sm" operation="transfer.recover" base={{ line_id: l.id }} fields={[number('quantity', `Quantity (${l.unit})`, l.on_the_way), note('What happened')]} /></div> : null}
          </div>
        ))}</Section>
      </Split>
    </>
  );
}
