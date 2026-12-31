import type { Metadata } from 'next';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDateTime } from '@/lib/format';
import { read } from '@/lib/core/queries';
import type { Incident } from '@/lib/growth/types';
import { Do } from '@/components/growth/shared';
import { ReportItem } from '@/components/growth/products';
import { moment, person } from '@/components/contracts/shared';
import { History } from '@/components/decision';
import { LINK, note, pick, text } from '@/components/engineering/shared';
import { isId } from '@/components/stock/shared';
import { Badge, Empty, Facts, NextStep, PageHeader, Row, Section, Split, StateBadge } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Product incident' };

export default async function IncidentPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = isId(id) ? await read<Incident | null>('get_product_incident', { p_id: id }) : null;
  if (!d) notFound();
  const { can } = d, base = { incident_id: d.id };
  const act = <>
    {can.fix ? <Do op="customer.incident" base={{ ...base, step: 'fixed' }} variant="primary" label="Record the correction" title="Record the correction" fields={[note('What was corrected, and in which version', true, 'correction')]} /> : null}
    {can.close ? <Do op="customer.incident" base={{ ...base, step: 'close' }} variant="primary" label="Close it" confirm="Close this incident?" disabledReason={d.waiting ? 'Every customer must confirm first.' : null} /> : null}
    {can.reopen ? <Do op="customer.incident" base={{ ...base, step: 'reopen' }} label="Open it again" title="Open it again" fields={[note('What still happens')]} /> : null}</>;
  return (
    <>
      <PageHeader back={{ href: `/products/${d.product_id}`, label: d.product }} kicker={<><span className="num">{d.ref}</span> · Incident</>} title={d.title} state={<><StateBadge kind="cu_incident" state={d.state} />{d.major ? <Badge tone="danger">Major</Badge> : null}</>} />
      {d.state === 'closed' ? <NextStep idle text={`Closed by ${d.closed_by_name}, ${fmtDateTime(d.closed_at)}.`} /> : d.state === 'open' ? <NextStep mine={can.fix} holder={can.fix ? null : d.owner_name} text="Find the cause and record the correction.">{act}</NextStep>
        : <NextStep mine={can.close && !d.waiting} text={d.waiting ? `Corrected. ${d.waiting} of ${d.affected} ${d.affected === 1 ? 'customer has' : 'customers have'} not confirmed yet.` : 'Corrected and confirmed. The product lead closes it.'}><span className="flex flex-wrap gap-2">{act}</span></NextStep>}
      <Split sideLabel="This incident" side={<>
        <Section title="Details"><Facts items={[['Product', <Link key="p" className={LINK} href={`/products/${d.product_id}`}>{d.product} {d.version}</Link>], ['Release', d.release ? <Link key="r" className={LINK} href={`/products/releases/${d.release.id}`}>{d.release.ref}</Link> : null], ['First seen', <span key="s" className="num">{fmtDateTime(d.started_at)}</span>], ['Corrected by', d.owner_name], ['Customers', d.affected]]} /></Section>
        <Section title="History"><History events={d.history} /></Section></>}>
        <Section title="What happens"><Row><p className="whitespace-pre-line">{d.impact}</p></Row><Row><p className="font-semibold">What the user can do now</p><p className="whitespace-pre-line">{d.workaround}</p></Row>{d.correction ? <Row><p className="font-semibold">Correction</p><p className="whitespace-pre-line">{d.correction}</p></Row> : null}</Section>
        <Section title="Your customers" count={d.reports.length} action={d.customers.length && d.state !== 'closed' ? <Do op="customer.report" kit="report" size="sm" base={base} label="Add a customer" title="Case of one customer" fields={[pick('customer_id', 'Customer', d.customers, { required: true }), text('reporter', 'Who told us', '', { required: true }), text('channel', 'How', '', { required: true }), note('What they said', true, 'summary'), person('owner_id', 'Who answers them', null, { required: false }), moment('next_response_at', 'Next answer by')]} /> : null}>
          {d.reports.length ? d.reports.map((r) => <ReportItem key={r.id} r={r} title={<Link className={LINK} href={`/products/customers/${r.customer_id}`}>{r.customer}</Link>} />) : <Empty>No customer of yours is affected. {d.affected ? 'Others are answered by their own contact.' : ''}</Empty>}</Section>
      </Split>
    </>
  );
}
