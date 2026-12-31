import type { Metadata } from 'next';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { projectChoices } from '@/lib/data';
import { subjectHref } from '@/lib/labels';
import { read } from '@/lib/core/queries';
import { OWNERS, type ProjectStock } from '@/lib/stock';
import { Action } from '@/components/action';
import { LINK, packageField, pick, text } from '@/components/engineering/shared';
import { choices, day, DemandRow, isId, IssueRow, List, Moves, number, qty, SupplyRow, TransferRow } from '@/components/stock/shared';
import { ProjectLink } from '@/components/project-link';
import { Badge, Empty, Notice, PageHeader, Row, RowLink, Section, StateBadge } from '@/components/ui/display';
import { Table, Td, Th, Tr } from '@/components/ui/table';

export const metadata: Metadata = { title: 'Project stock' };

export default async function ProjectStockPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = isId(id) ? await read<ProjectStock | null>('get_project_stock', { p_project: id }) : null;
  if (!d) notFound();
  const { project: p, can } = d;
  const [items, places, file] = can.ask ? await Promise.all([choices('items'), choices('places'), projectChoices(id)]) : [[], [], null];
  return (
    <>
      <div>
        <PageHeader kicker={<ProjectLink project={p} />} title="Project stock" actions={<><StateBadge kind="project" state={p.stage} />{can.ask && file ? <Action label="Request stock" variant="primary" operation="demand.save" base={{ project_id: id }} redirectTo="/stock/requests/{demand_id}" fields={[pick('item_id', 'Item', items, { required: true }), number('quantity', 'Quantity'), text('intended_use', 'What it is for', '', { required: true }), day('needed_on', 'Needed on', '', { required: true }), packageField(file.packages), pick('destination_id', 'Deliver to', places), { name: 'one_piece', label: 'It must be one unbroken piece', type: 'checkbox', help: 'For cable or pipe that cannot be joined.' }]} /> : null}</>} />
        {p.is_paused ? <Notice tone="danger" title="This project is paused">New requests wait until management resumes it.</Notice> : null}
      </div>
      <Section title="Requests" count={d.demands.length} className="mb-5"><List rows={d.demands} empty="This project has not asked for stock.">{(x) => <DemandRow key={x.id} x={x} />}</List></Section>
      <Section title="Deliveries" count={d.supplies.length} className="mb-5"><List rows={d.supplies} empty="No delivery is recorded for this project.">{(x) => <SupplyRow key={x.id} x={x} />}</List></Section>
      {d.transfers.length ? <Section title="Transfers" count={d.transfers.length} className="mb-5">{d.transfers.map((x) => <TransferRow key={x.id} x={x} />)}</Section> : null}
      <Section title="With people" count={d.issues.length} className="mb-5"><List rows={d.issues} empty="Nobody holds goods for this project.">{(x) => <IssueRow key={x.id} x={x} />}</List></Section>
      {d.places.length ? <Section title="Site stores" count={d.places.length} className="mb-5">{d.places.map((x) => <RowLink key={x.id} href={`/stock/places/${x.id}`} title={x.name} meta={<span>Kept by {x.custodian}</span>} right={!x.is_active ? <Badge>Closed</Badge> : undefined} />)}</Section> : null}
      <Section title="What came, what went, what is here" count={d.reconcile.length} className="mb-5">
        {d.reconcile.length ? <Table label="What came, what went, what is here" minWidth="56rem" stickyFirst
          head={<><Th>Item</Th>{['Received', 'Moved in', 'Used', 'Moved out', 'Given back', 'Written off', 'Installed', 'With people', 'In store'].map((h) => <Th key={h} num>{h}</Th>)}<Th>Check</Th></>}>
          {d.reconcile.map((r) => <Tr key={`${r.item_id}${r.owner_kind}`}><Td className="min-w-40"><Link className={LINK} href={`/stock/items/${r.item_id}`}>{r.item}</Link> <span className="text-muted">{r.unit}{r.owner_kind !== 'company' ? `, ${OWNERS[r.owner_kind].toLowerCase()}` : ''}</span></Td>
            {[Number(r.received) + Number(r.opening) + Number(r.found), r.moved_in, r.used, r.moved_out, r.handed_over, r.written_off, r.installed, r.issued, Number(r.in_store) + Number(r.in_repair)].map((n, i) => <Td key={i} num>{Number(n) ? qty(Number(n)) : '–'}</Td>)}<Td>{r.balanced ? <Badge tone="ok">Balanced</Badge> : <Badge tone="danger">Does not balance</Badge>}</Td></Tr>)}
        </Table> : <Empty>No goods have moved for this project.</Empty>}
      </Section>
      <Section title="To settle before the project can close" count={d.blockers.length} className="mb-5">{d.blockers.length ? <ul>{d.blockers.map((b, i) => { const href = subjectHref(b.type, b.id); return <Row as="li" key={i}>{href ? <Link className={LINK} href={href}>{b.text}</Link> : b.text}</Row>; })}</ul> : <p className="px-4 py-3 text-sm font-semibold text-ok">Stock does not hold up the closure.</p>}</Section>
      <Section title="Latest movements" count={d.moves.length}><Moves rows={d.moves} /></Section>
    </>
  );
}
