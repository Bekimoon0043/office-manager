import type { Metadata } from 'next';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { read } from '@/lib/core/queries';
import { CONTRACT_KINDS, type ProjectContracts } from '@/lib/contracts';
import { choose } from '@/lib/stock';
import { Action } from '@/components/action';
import { pick } from '@/components/engineering/shared';
import { ProjectLink } from '@/components/project-link';
import { contractFields } from '@/components/contracts/fields';
import { choices, ContractRow, EventRow, PermitItem } from '@/components/contracts/shared';
import { isId, List } from '@/components/stock/shared';
import { Button } from '@/components/ui/button';
import { PageHeader, Row, Section, StateBadge } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Project contracts' };

export default async function ProjectContractsPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = isId(id) ? await read<ProjectContracts | null>('get_project_contracts', { p_project: id }) : null;
  if (!d) notFound();
  const first = !d.contracts.some((c) => c.kind === 'client');
  const packages = d.can.contract ? await choices('packages', id) : [];
  return (
    <>
      <div><PageHeader kicker={<ProjectLink project={d.project} />} title="Project contracts" actions={<><StateBadge kind="project" state={d.project.stage} />
        {d.can.log ? <Button asChild variant="primary"><Link href={`/contracts/new?project=${id}`}>Record an instruction or delay</Link></Button> : null}
        {d.can.contract ? <Action label="Add a contract" operation="contract.save" base={{ project_id: id }} redirectTo="/contracts/{contract_id}" description="Copy it from the signed paper. Two people check it before anything counts from it." fields={[pick('kind', 'Contract', choose(CONTRACT_KINDS), { required: true, defaultValue: first ? 'client' : '' }), ...contractFields({ project: id, packages })]} /> : null}</>} /></div>
      {d.permits.length ? <Section title="Changed work that may proceed" count={d.permits.length} className="mb-5">{d.permits.map((t) => <PermitItem key={t.id} t={t} can={false} />)}</Section> : null}
      <Section title="Contracts" count={d.contracts.length} className="mb-5"><List rows={d.contracts} empty="No contract that you can open is recorded here yet.">{(c) => <ContractRow key={c.id} c={c} showProject={false} />}</List></Section>
      <Section title="Instructions and delays" count={d.events.length} className="mb-5"><List rows={d.events} empty="Nothing is recorded yet.">{(e) => <EventRow key={e.id} e={e} showProject={false} />}</List></Section>
      {d.me.money ? <Section title="To settle before the project can close" count={d.blockers.length}>{d.blockers.length ? <ul>{d.blockers.map((b, i) => <Row as="li" key={i}>{b}</Row>)}</ul> : <p className="px-4 py-3 text-sm font-semibold text-ok">Contracts do not stop the closing.</p>}</Section> : null}
    </>
  );
}
