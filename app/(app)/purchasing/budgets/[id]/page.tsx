import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDateTime } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { TAX, type BudgetDetail } from '@/lib/buying';
import { Action } from '@/components/action';
import { DocRef, LINK, note, text } from '@/components/engineering/shared';
import { BudgetMeter, budgetFacts, money, MoneyFigures, paper } from '@/components/buying/shared';
import { isId, number } from '@/components/stock/shared';
import { Badge, Empty, PageHeader, Section, Split } from '@/components/ui/display';

export const metadata = { title: 'Budget line' };

export default async function BudgetPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = isId(id) ? await read<BudgetDetail | null>('get_buy_budget', { p_id: id }) : null;
  if (!d) notFound();
  const b = d.budget;
  return (
    <>
      <PageHeader back={{ href: '/purchasing?view=money', label: 'Payments and budgets' }} kicker={<><span className="num">{b.ref}</span> · {b.project ?? 'Company'}{b.package ? `, ${b.package}` : ''} · {TAX[b.tax_basis]}</>} title={b.name} state={b.state === 'closed' ? <Badge>Closed</Badge> : undefined} actions={<>{d.can.set ? <Action label="Change the budget" operation="budget.save" base={{ budget_id: b.id }} description="The earlier amount stays on the record." fields={[text('name', 'Name', b.name, { required: true }), number('amount', `Approved amount (${b.currency})`, b.amount), note('Reason', true, 'reason'), paper('Approval or new cost plan', { project: b.project_id, cls: 'FILE.A09' }), { name: 'closed', label: 'Close this line for new orders', type: 'checkbox', defaultValue: b.state === 'closed' }]} /> : null}</>} />
      <Section className="mb-5"><BudgetMeter b={b} /><MoneyFigures items={budgetFacts(b)} /></Section>
      <Split side={
        <Section title="Approved amounts" count={d.versions.length} className="mb-5">{d.versions.map((v) => <div key={v.version} className="flex flex-wrap items-start justify-between gap-3 border-b border-rule px-4 py-3 text-sm"><div><p>{v.reason}</p><p className="num text-muted">{v.set_by_name}, {fmtDateTime(v.set_at)}</p><DocRef doc={v.document} files /></div><span className="num font-semibold">{money(v.amount, b.currency)}</span></div>)}</Section>
      }>
        <Section title="What changed it" count={d.postings.length}>{d.postings.length ? d.postings.map((p) => <div key={p.id} className="flex flex-wrap items-start justify-between gap-3 border-b border-rule px-4 py-3 text-sm"><div><p>{p.reason}</p><p className="num text-muted">{p.kind === 'commit' ? 'Ordered' : 'Invoice matched'}{p.order_id ? <>, <Link className={LINK} href={`/purchasing/orders/${p.order_id}`}>{p.order}</Link></> : null}, {p.actor}, {fmtDateTime(p.posted_at)}</p></div><span className="num font-semibold">{money(p.amount, b.currency)}</span></div>) : <Empty>Nothing is ordered against this line yet.</Empty>}</Section>
      </Split>
    </>
  );
}
