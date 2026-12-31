import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDate, fmtDateTime, todayInCompanyTz } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { CLOSING_KINDS, PURPOSES, choose, unitName, type IssueDetail } from '@/lib/stock';
import { Action, type FieldSpec } from '@/components/action';
import { History } from '@/components/decision';
import { DocRef, LINK, note, pick, text } from '@/components/engineering/shared';
import { CaseRow, day, Figures, isId, number, paper, qty } from '@/components/stock/shared';
import { Empty, Facts, PageHeader, Row, Section, Split, StateBadge } from '@/components/ui/display';
import { StepPanel } from '@/components/buying/steps';
import { Journey } from '@/components/buying/journey';

export const metadata = { title: 'Goods given out' };

export default async function IssuePage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = isId(id) ? await read<IssueDetail | null>('get_stock_issue', { p_id: id }) : null;
  if (!d) notFound();
  const { issue: k, can } = d;
  const base = { issue_id: k.id }; const due = k.extended_to ?? k.due_on;
  const decide = d.closings.some((c) => c.can_decide);
  const step = can.receive ? 'Count what you received and confirm it.' : k.on_the_way > 0 ? `${k.holder} must confirm what arrived.` : decide ? 'Check what was returned or used.' : k.state === 'checking' ? 'Waiting for a check by someone else.' : k.left > 0 ? (k.purpose === 'loan' ? can.holder ? `Return it${due ? ` by ${fmtDate(due)}` : ''}.` : `${k.holder} returns it${due ? ` by ${fmtDate(due)}` : ''}.` : k.purpose === 'installation' ? 'Record the installation or return what is left.' : 'Report what was used or return what is left.') : k.with_holder > 0 ? 'Recorded as fitted. It counts once the position is verified.' : 'Everything is settled.';
  const parts = k.parts.map((p) => ({ value: p, label: p }));
  return (
    <>
      <PageHeader back={{ href: '/stock', label: 'Stock and assets' }} kicker={<><span className="num">{k.ref}</span> · {PURPOSES[k.purpose]}</>} title={`${unitName(k)}, ${qty(k.quantity, k.unit)}`} state={<StateBadge kind="stock_issue" state={k.state} />} />
      <Journey kind="stock_issue" state={k.state} history={d.history} />
      <StepPanel text={step} idle={!can.receive && !k.on_the_way && !decide && k.state !== 'checking' && !(k.left > 0)} mine={can.receive || decide || (can.holder && k.left > 0 && k.state !== 'checking' && !k.on_the_way)} to={!can.receive && !k.on_the_way && decide && { href: '#closings', label: 'Go to the report' }}>
        {can.receive ? <Action label="Confirm receipt" variant="primary" operation="issue.receive" base={base} fields={[number('quantity', `Quantity you received (${k.unit})`, k.on_the_way), note('What is missing or damaged', false, 'note', 'Needed when you received less.')]} /> : null}
        {can.use ? <Action label={k.purpose === 'spares' ? 'Report handover to the client' : 'Report use'} variant={k.purpose !== 'loan' && !k.on_the_way && k.state !== 'checking' && can.holder ? 'primary' : 'secondary'} operation="issue.use" base={base} description={k.purpose === 'installation' ? 'For a numbered position, record the installation on its work front instead. Use this for material such as cable.' : undefined} fields={[
          pick('kind', 'What happened', choose(CLOSING_KINDS).filter((c) => (k.purpose === 'spares' ? ['client', 'waste'] : ['use', 'waste']).includes(c.value)), { required: true, defaultValue: k.purpose === 'spares' ? 'client' : 'use' }), number('quantity', `Quantity (${k.unit})`, k.left), text('activity', 'Where or for which work', '', { required: true }), day('happened_on', 'Date', todayInCompanyTz()),
          paper(k.purpose === 'spares' ? 'Signed handover list' : 'Photo or record', { project: k.project_id, cls: 'FILE.A42', help: k.purpose === 'consumption' ? undefined : 'Required, except for waste.' }), note('Note', false, 'note', 'Needed for waste.')]} /> : null}
        {can.return ? <Action label="Return" variant={can.holder && !k.on_the_way && k.state !== 'checking' ? 'primary' : 'secondary'} operation="issue.return" base={base} description="The custodian checks it. It stays in your name until then." fields={[number('quantity', `Quantity (${k.unit})`, k.left), pick('location_id', 'Where', d.return_to, { required: true, defaultValue: k.location_id }), note('Condition', false)]} /> : null}
        {can.recover ? <Action label="It came back undelivered" operation="issue.recover" base={base} fields={[number('quantity', `Quantity (${k.unit})`, k.on_the_way), note('What happened')]} /> : null}
        {can.extend ? <Action label="Extend the return date" operation="issue.extend" base={base} description="The first date stays on the record." fields={[day('extended_to', 'New date', due, { required: true }), note('Reason', true, 'reason')]} /> : null}
        {can.loss ? <Action label="Report a loss" operation="issue.loss" base={base} description="It stays in the holder's name until the loss is decided." fields={[number('quantity', `Quantity (${k.unit})`, k.with_holder), note('What happened')]} /> : null}
      </StepPanel>
      <Figures items={[[`given out (${k.unit})`, qty(k.quantity)], ['not confirmed yet', qty(k.on_the_way), k.on_the_way > 0], ['in the holder’s name', qty(k.with_holder)], ['still to report', qty(k.left)]]} />
      <Split side={<>
        <Section title="Details" className="mb-5"><Facts items={[['Unit', <Link key="u" className={LINK} href={`/stock/units/${k.batch_id}`}>{unitName(k)} ({k.batch_ref})</Link>], ['Holder', k.holder], ['From', k.place], ['Given out', `${fmtDateTime(k.issued_at)} by ${k.issued_by_name}`], ['Return by', due ? <span key="d">{fmtDate(due)}{k.extended_to ? <span className="text-muted"> (first agreed {fmtDate(k.due_on)})</span> : null}</span> : null], ['Project', k.project_id && k.project_open ? <Link key="p" className={LINK} href={`/projects/${k.project_id}/stock`}>{k.project}</Link> : k.project], ['Work package', k.package], ['Request', k.demand ? <Link key="r" className={LINK} href={`/stock/requests/${k.demand.id}`}>{k.demand.ref}</Link> : null], ['For repair', k.service ? <Link key="s" className={LINK} href={`/stock/services/${k.service.id}`}>{k.service.ref}</Link> : null], ['Condition', k.condition], ['Exact measurements', k.accurate_work ? 'Yes, calibration was valid' : null], ['Parts', k.parts.join(', ')], ['Note', k.note], ['Record', k.document ? <DocRef key="x" doc={k.document} files /> : null]]} /></Section>
        {d.cases.length ? <Section title="Discrepancies" count={d.cases.length} className="mb-5">{d.cases.map((c) => <CaseRow key={c.id} x={c} />)}</Section> : null}
        <Section title="History" count={d.history.length}><History events={d.history} /></Section>
      </>}>
        <Section id="closings" title="Returned and used" count={d.closings.length} className="mb-5">{d.closings.length ? d.closings.map((c) => (
          <Row key={c.id} emphasis={Boolean(c.can_decide)}>
            <div className="flex flex-wrap items-center justify-between gap-2"><p><span className="font-semibold">{CLOSING_KINDS[c.kind]}</span> <span className="num">{qty(c.quantity, k.unit)}</span>{c.activity ? `, ${c.activity}` : ''}{c.place ? `, to ${c.place}` : ''}</p><StateBadge kind="stock_closing" state={c.state} /></div>
            <p className="text-muted">{c.reported_by_name}, <span className="num">{fmtDateTime(c.reported_at)}</span>{c.note ? ` · ${c.note}` : ''}</p>
            {c.document ? <DocRef doc={c.document} files /> : null}
            {c.decided_by_name ? <p>{c.decided_by_name}: {c.kind === 'return' && c.state === 'accepted' ? `${qty(c.good_quantity)} back in stock, ${qty(c.poor_quantity)} on hold` : c.state === 'accepted' ? 'confirmed' : 'refused'}{c.missing_parts?.length ? `. Missing: ${c.missing_parts.join(', ')}` : ''}{c.decision_note ? `. ${c.decision_note}` : ''}</p> : null}
            {c.can_decide ? <div className="mt-2 flex flex-wrap gap-2 empty:hidden">{c.kind === 'return' ? <Action label="Check the return" variant="primary" size="sm" operation="issue.accept" base={{ closing_id: c.id }} description="Enter zero in both when nothing came back." fields={[number('good', `Good, back to stock (${k.unit})`, c.quantity), number('poor', `Needs a check, on hold (${k.unit})`, 0), ...(parts.length ? [{ name: 'missing_parts', label: 'Parts that are missing', type: 'multiselect', options: parts } as FieldSpec] : []), text('bin', 'Shelf or bin', ''), note('What is wrong or missing', false, 'note', 'Needed unless everything came back in order.')]} />
              : <><Action label="Confirm" variant="primary" size="sm" operation="issue.confirm" base={{ closing_id: c.id, outcome: 'accept' }} fields={[note('Note', false)]} /><Action label="Refuse" size="sm" operation="issue.confirm" base={{ closing_id: c.id, outcome: 'refuse' }} description="The goods stay in the holder's name." fields={[note('What is wrong')]} /></>}</div> : null}
          </Row>
        )) : <Empty>Nothing has been reported.</Empty>}</Section>
        {d.fitted.length ? <Section title="Fitted at" count={d.fitted.length} className="mb-5">{d.fitted.map((f, n) => <p key={n} className="border-b border-rule px-4 py-2 text-sm">{f.readable ? <Link className={LINK} href={`/engineering/fronts/${f.front_id}#points`}>{f.where}</Link> : f.where}<span className="text-muted"> · {f.counted ? 'verified' : 'waiting for verification'}</span></p>)}</Section> : null}
      </Split>
    </>
  );
}
