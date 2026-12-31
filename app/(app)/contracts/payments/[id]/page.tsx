import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDate, fmtNumber } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { CERT_KINDS, type CertDetail } from '@/lib/contracts';
import { Action } from '@/components/action';
import { History } from '@/components/decision';
import { DocRef, LINK, note, pick, text } from '@/components/engineering/shared';
import { Decision, money, MoneyFigures, paper } from '@/components/buying/shared';
import { receiptFields } from '@/components/contracts/fields';
import { choices, ITEM, projectLink } from '@/components/contracts/shared';
import { day, isId, List, number, qty } from '@/components/stock/shared';
import { Badge, Facts, PageHeader, Section, Split, StateBadge } from '@/components/ui/display';
import { StepPanel } from '@/components/buying/steps';
import { Journey } from '@/components/buying/journey';

export const metadata = { title: 'Client payment' };

export default async function CertificatePage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = isId(id) ? await read<CertDetail | null>('get_com_cert', { p_id: id }) : null;
  if (!d) notFound();
  const { cert: t, can, position: p } = d;
  const m = (n: number | null | undefined) => money(n ?? 0, t.currency);
  const project = t.project_id; const work = ['interim', 'final'].includes(t.kind);
  const mandates = can.record ? await choices('mandates', t.contract_id) : [];
  const certified = ['checking', 'certified'].includes(t.state);
  const cls = { interim: 'FILE.A11', final: 'FILE.A12', advance: 'FILE.A10', retention: 'FILE.A13', reimbursement: 'FILE.A11' }[t.kind] ?? 'FILE.A11';
  const step = ({ review: 'The project owner and the financial approver check it.', returned: 'It was returned. Prepare it again on the contract page.', ready: 'Send it to the client, then record it here.', applied: 'Get the certificate from the client.', checking: 'The financial approver compares the certificate.', cancelled: 'This application was cancelled.',
    certified: Number(t.open) <= 0 ? 'Paid in full.' : !t.invoice_no ? 'Send the invoice.' : `Collect ${m(t.open)}, due ${fmtDate(t.due_on)}.` } as Record<string, string>)[t.state];
  return (
    <>
      <PageHeader back={{ href: '/contracts?view=money', label: 'Contracts' }} kicker={<><span className="num">{t.ref}</span> · {CERT_KINDS[t.kind]} · {projectLink(project, t.project)} · <Link className={LINK} href={`/contracts/${t.contract_id}`}>{t.contract}</Link></>} title={t.certificate_no ? `Certificate ${t.certificate_no}, ${t.period}` : t.period} state={<><StateBadge kind="com_cert" state={t.state} />{t.late ? <Badge tone="danger">Overdue</Badge> : null}</>} />
      <Journey kind="com_cert" state={t.state} history={d.history} />
      <StepPanel text={step} reviews={[d.review]} decide="Compare it with the papers and decide." wait={['review', 'checking'].includes(t.state) ? step : null} idle={t.state === 'cancelled' || (t.state === 'certified' && Number(t.open) <= 0)} mine={can.sent || can.record || can.invoice || can.receipt} to={t.state === 'returned' && { href: `/contracts/${t.contract_id}`, label: 'Open the contract' }}>
        {can.sent ? <Action label="It was sent" variant="primary" operation="certificate.sent" base={{ cert_id: id }} fields={[day('applied_on', 'Sent on', '', { required: true }), text('reference', 'Letter number', '', { required: true }), day('expected_on', 'Certificate expected by', '', { required: true })]} /> : null}
        {can.record ? <Action label="Record the certificate" variant="primary" operation="certificate.record" base={{ cert_id: id }} description="Copy the amounts of the client. The app works out the net amount and finance checks it." fields={[text('certificate_no', 'Certificate number', '', { required: true }), day('certified_on', 'Date', '', { required: true }), pick('mandate_id', 'Certified by', mandates, { required: true, help: 'Only people checked on the contract page are listed.' }), number('certified_total', `${work ? 'Certified since the start' : 'Certified'} (${t.currency})`), ...(work ? [text('recovery', 'Taken off for the advance', '', { type: 'number', help: `${m(p.advance_open)} is still to be recovered.` }), text('retention', 'Retention', '', { type: 'number' })] : []), { name: 'deductions', label: 'Other deductions', type: 'rows', columns: [{ name: 'what', label: 'Reason', optional: true }, { name: 'amount', label: 'Amount', optional: true }] }, text('tax_amount', 'Tax on top', '', { type: 'number' }), paper('Certificate', { project, cls, required: true })]} /> : null}
        {can.invoice ? <Action label="Record the invoice" variant="primary" operation="certificate.invoice" base={{ cert_id: id }} fields={[text('invoice_no', 'Invoice number', '', { required: true }), day('invoiced_on', 'Invoice date', '', { required: true }), day('due_on', 'Due on', '', { required: true }), text('due_basis', 'Clause that sets this date', '', { required: true }), paper('Invoice', { project, cls, required: true })]} /> : null}
        {can.receipt ? <Action label="Record a payment" variant={can.invoice ? 'secondary' : 'primary'} operation="receipt.record" base={{ contract_id: t.contract_id }} description="Record it from the bank record. The financial approver checks it before it counts." fields={receiptFields(t.currency, project, [{ value: t.id, label: `${t.certificate_no}, ${m(t.open)} open` }])} /> : null}
        {can.cancel ? <Action label="Cancel" variant="danger" title="Cancel this application" operation="certificate.cancel" base={{ cert_id: id }} fields={[note('Reason')]} /> : null}
      </StepPanel>
      <Split side={
        <Section title="History" count={d.history.length}><History events={d.history} /></Section>
      }>
        <Decision id="decision" a={d.review?.request.state === 'open' || t.state === 'returned' ? d.review : null} />
        {certified ? <Section title="Certificate" className="mb-5"><MoneyFigures items={[...(work ? [['certified in all', m(t.certified_total)], ['certified before', m(t.prior_certified)]] as Array<[string, React.ReactNode]> : []), ['this certificate', m(t.gross)], ['net', m(t.net)], ['not paid', m(t.open), t.late]]} />
          {([['Advance recovered', t.recovery], ['Retention', t.retention], ...(t.deductions ?? []).map((x): [string, number] => [x.what, x.amount])] as Array<[string, number | null]>).filter(([, n]) => Number(n)).map(([l, n]) => <p key={l} className={`${ITEM} flex items-start justify-between gap-3`}><span>{l}</span><span className="num">− {m(n)}</span></p>)}{Number(t.tax_amount) ? <p className={`${ITEM} flex items-start justify-between gap-3`}><span>Tax on top</span><span className="num">{m(t.tax_amount)}</span></p> : null}</Section> : null}
        <Section title="Details" className="mb-5"><Facts items={[[work ? 'Applied for in all' : 'Applied for', m(t.applied_total)], ['Based on', t.basis], ['Left out', t.not_included], ['Sent', t.applied_on ? `${fmtDate(t.applied_on)}, ${t.applied_ref}` : null], ['Application', t.document ? <DocRef key="a" doc={t.document} files /> : null], ['Certified', t.certified_on ? `${fmtDate(t.certified_on)}, ${t.certified_by ?? ''}` : null], ['Certificate', t.certificate ? <DocRef key="c" doc={t.certificate} files /> : null], ['Invoice', t.invoice_no ? `${t.invoice_no}, ${fmtDate(t.invoiced_on)}` : null], ['Due', t.due_on ? `${fmtDate(t.due_on)}, ${t.due_basis}` : null], ['Invoice file', t.invoice ? <DocRef key="i" doc={t.invoice} files /> : null]]} /></Section>
        {d.lines.length ? <Section title="Quantities done since the start" count={d.lines.length} className="mb-5">{d.lines.map((l) => <p key={l.code} className={`${ITEM} flex flex-wrap items-start justify-between gap-3`}><span><span className="font-semibold">{l.code}</span> {l.description}, {qty(l.quantity, l.unit)}</span><span className="num">{m(l.amount)}{Number(l.prior) ? <span className="block text-muted">{fmtNumber(l.prior)} before</span> : null}</span></p>)}</Section> : null}
        {t.state === 'certified' ? <Section title="Received" count={d.received.length} className="mb-5"><List rows={d.received} empty="Nothing was received for this certificate yet.">{(r) => <p key={r.ref} className={`${ITEM} flex flex-wrap items-start justify-between gap-3`}><span>{fmtDate(r.received_on)}, bank {r.bank_ref} <span className="num text-muted">{r.ref}</span></span><span className="flex items-center gap-2"><StateBadge kind="com_check" state={r.state} /><span className="num font-semibold">{m(r.amount)}</span></span></p>}</List></Section> : null}
      </Split>
    </>
  );
}
