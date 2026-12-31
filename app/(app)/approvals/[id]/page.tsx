import { notFound, redirect } from 'next/navigation';
import { read } from '@/lib/core/queries';
import type { Approval } from '@/lib/types';
import { decidedAt } from '@/lib/decisions';
import { RequestRecord } from '@/components/decisions/record';
import { PageHeader, StateBadge } from '@/components/ui/display';

export const metadata = { title: 'Decision' };

export default async function ApprovalPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const a = await read<Approval | null>('get_approval', { p_id: id });
  if (!a) notFound();
  // decided next to the goods, the figures or the comparison of the two documents
  const elsewhere = decidedAt(a.subject?.type, a.subject?.id);
  if (elsewhere) redirect(elsewhere);
  const r = a.request;
  return (
    <>
      <PageHeader kicker={<>{r.ref} · {r.action_code} {r.action?.title ?? ''}</>} title={r.title} back={{ href: '/approvals', label: 'Decisions' }} state={<StateBadge kind="approval" state={r.state} />} />
      <RequestRecord a={a} />
    </>
  );
}
