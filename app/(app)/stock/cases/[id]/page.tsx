import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDate, fmtDateTime } from '@/lib/format';
import { subjectHref } from '@/lib/labels';
import { read } from '@/lib/core/queries';
import { CASE_KINDS, unitName, type CaseDetail } from '@/lib/stock';
import { Action } from '@/components/action';
import { History } from '@/components/decision';
import { LINK, note, pick } from '@/components/engineering/shared';
import { ChangeRow, day, isId, number, paper, placeText, qty } from '@/components/stock/shared';
import { Badge, Facts, PageHeader, Section, Split, StateBadge } from '@/components/ui/display';
import { StepPanel } from '@/components/buying/steps';

export const metadata = { title: 'Discrepancy' };

export default async function CasePage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = isId(id) ? await read<CaseDetail | null>('get_stock_case', { p_id: id }) : null;
  if (!d) notFound();
  const { case: q, can, unit: u } = d;
  const waiting = d.changes.some((c) => c.state === 'review');
  const step = q.state === 'closed' ? 'This is settled.' : waiting ? 'The correction waits for its decision.' : q.owner_id === d.me.id ? `Find out what happened by ${fmtDate(q.check_on)}, then settle it.` : `${q.owner} finds out what happened by ${fmtDate(q.check_on)}.`;
  const own = q.state === 'open' && q.owner_id === d.me.id && !waiting;
  return (
    <>
      <PageHeader back={{ href: '/stock', label: 'Stock and assets' }} kicker={<><span className="num">{q.ref}</span> · {CASE_KINDS[q.kind]}</>} title={q.title} state={<><StateBadge kind="stock_record" state={q.state} />{q.late ? <Badge tone="danger">Late</Badge> : null}</>} />
      <StepPanel text={step} idle={q.state === 'closed'} mine={own} to={waiting && q.state !== 'closed' && { href: '#correction', label: 'See the correction' }}>
        {can.close && !waiting ? <Action label="Settle it" variant={own ? 'primary' : 'secondary'} operation="case.close" base={{ case_id: q.id }} description="Goods that are still missing cannot be closed here. Submit them as a loss instead." fields={[note('What was found and done', true, 'resolution')]} /> : null}
        {can.write_off ? <Action label="Submit as a loss" operation="adjust.submit" base={{ case_id: q.id }} redirectTo="/stock/changes/{adjustment_id}" description="A reviewer and finance decide. The records stay as they are until then." fields={[...(!u && d.goods.length ? [pick('batch_id', 'Missing goods', d.goods, { required: true })] : []), number('quantity', 'Quantity', q.quantity ?? 1), note('What happened', true, 'cause'), note('What prevents it next time', true, 'corrective'), paper('Evidence', { required: true })]} /> : null}
        {can.assign ? <Action label="Give it to someone else" operation="case.assign" base={{ case_id: q.id }} fields={[{ name: 'owner_id', label: 'Who looks into it', type: 'person', required: true }, day('check_on', 'Check by', q.check_on, { required: true }), note('Reason', true, 'reason')]} /> : null}
      </StepPanel>
      <Split side={
        <Section title="History" count={d.history.length}><History events={d.history} /></Section>
      }>
        <Section title="Details" className="mb-5"><Facts items={[['What was seen', q.details], ['Quantity', q.quantity !== null ? qty(q.quantity) : null], ['Unit', u ? <Link key="u" className={LINK} href={`/stock/units/${u.id}`}>{unitName(u)} ({u.ref})</Link> : null], ['On record', d.places.map(placeText).join('; ')], ['Place', q.place], ['Comes from', d.link ? <Link key="l" className={LINK} href={subjectHref(d.link.type, d.link.id)!}>{d.link.ref}</Link> : null], ['Opened', `${q.opened_by_name ?? 'The platform'}, ${fmtDateTime(q.opened_at)}`], ['With', q.owner], ['Settled', q.closed_at ? `${q.closed_by_name ?? 'The platform'}, ${fmtDateTime(q.closed_at)}` : null], ['Outcome', q.resolution]]} /></Section>
        {d.changes.length ? <Section id="correction" title="Correction" className="mb-5">{d.changes.map((c) => <ChangeRow key={c.id} x={c} />)}</Section> : null}
      </Split>
    </>
  );
}
