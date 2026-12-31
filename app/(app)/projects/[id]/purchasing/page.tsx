import type { Metadata } from 'next';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { subjectHref } from '@/lib/labels';
import { read } from '@/lib/core/queries';
import { TAX, type ProjectBuying } from '@/lib/buying';
import { choose } from '@/lib/stock';
import { Action } from '@/components/action';
import { LINK, note, pick, text } from '@/components/engineering/shared';
import { BudgetRow, CaseRow, choices, NeedRow, OrderRow, paper, requestFields, roundFields, RoundRow, ShipmentRow } from '@/components/buying/shared';
import { isId, List, number } from '@/components/stock/shared';
import { ProjectLink } from '@/components/project-link';
import { Notice, PageHeader, Row, Section, StateBadge } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Project purchasing' };

export default async function ProjectPurchasingPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = isId(id) ? await read<ProjectBuying | null>('get_project_buying', { p_project: id }) : null;
  if (!d) notFound();
  const { project: p, can } = d;
  const [needs, packages, ask] = await Promise.all([can.source && !p.is_paused ? choices('needs', id) : [], can.budget ? choices('packages', id) : [], can.ask ? requestFields([], id) : []]);
  const source = needs.length ? await roundFields({ project: id, needs }) : null;
  return (
    <>
      <div>
        <PageHeader kicker={<ProjectLink project={p} />} title="Project purchasing" actions={<><StateBadge kind="project" state={p.stage} />
          {can.ask ? <Action label="New request" variant={source ? 'secondary' : 'primary'} operation="request.save" base={{ project_id: id }} redirectTo="/purchasing/requests/{request_id}" description="Name the purpose first. You list the goods or services on the next page." fields={ask} /> : null}
          {source ? <Action label="Ask for offers" variant="primary" operation="round.save" redirectTo="/purchasing/rounds/{round_id}" description="The financial approver decides on this before any supplier is asked." fields={source} /> : null}
          {can.budget ? <Action label="Open a budget line" operation="budget.save" base={{ project_id: id }} redirectTo="/purchasing/budgets/{budget_id}" fields={[text('name', 'Name', '', { required: true }), pick('package_id', 'Work package', packages), text('currency', 'Currency', 'ETB', { required: true }), pick('tax_basis', 'Tax', choose({ included: TAX.included, excluded: TAX.excluded }), { required: true }), number('amount', 'Approved amount'), note('Where this amount comes from', true, 'reason'), paper('Approved cost plan', { project: id, cls: 'FILE.A09' })]} /> : null}</>} />
        {p.is_paused ? <Notice tone="danger" title="This project is paused">New requests wait until management resumes it.</Notice> : null}
      </div>
      <Section title="Needed" count={d.needs.length} className="mb-5"><List rows={d.needs} empty="Nothing was asked for yet.">{(x) => <NeedRow key={x.id} x={x} showProject={false} />}</List></Section>
      {d.rounds.length ? <Section title="Offers" count={d.rounds.length} className="mb-5">{d.rounds.map((x) => <RoundRow key={x.id} x={x} />)}</Section> : null}
      <Section title="Orders" count={d.orders.length} className="mb-5"><List rows={d.orders} empty="Nothing is ordered yet.">{(x) => <OrderRow key={x.id} x={x} showProject={false} />}</List></Section>
      {d.shipments.length ? <Section title="Shipments" count={d.shipments.length} className="mb-5">{d.shipments.map((x) => <ShipmentRow key={x.id} x={x} />)}</Section> : null}
      {d.cases.length ? <Section title="Problems with suppliers" count={d.cases.length} className="mb-5">{d.cases.map((x) => <CaseRow key={x.id} x={x} />)}</Section> : null}
      {d.budgets.length || can.budget ? <Section title="Budget lines" count={d.budgets.length} className="mb-5"><List rows={d.budgets} empty="No budget line is open. Nothing can be ordered without one.">{(x) => <BudgetRow key={x.id} x={x} />}</List></Section> : null}
      <Section title="To settle before the project can close" count={d.blockers.length}>{d.blockers.length ? <ul>{d.blockers.map((b, i) => { const href = b.open ? subjectHref(b.type, b.id) : null; return <Row as="li" key={i}>{href ? <Link className={LINK} href={href}>{b.text}</Link> : b.text}</Row>; })}</ul> : <p className="px-4 py-3 text-sm font-semibold text-ok">Purchases do not hold up the closure.</p>}</Section>
    </>
  );
}
