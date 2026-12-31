import { notFound, redirect } from 'next/navigation';
import { read } from '@/lib/core/queries';
import { isId } from '@/components/stock/shared';

const PATHS: Record<string, string> = { com_contract: '', com_event: 'events/', com_clock: 'deadlines/', com_notice: 'notices/', com_variation: 'variations/', com_claim: 'claims/', com_cert: 'payments/' };
const ANCHORS: Record<string, string> = { com_offer: 'offer', com_reply: 'reply', com_security: 'security', com_term: 'term', com_settlement: 'settlement', com_final: 'final', com_receipt: 'receipt', com_amendment: 'amendment', com_measure: 'measure', com_value: 'value', com_concession: 'concession', com_permit: 'permit', com_claim: 'claim' };

/** Opens a submission, answer, obligation or other part of a contract on the page that shows it. */
export default async function OpenContract({ params }: { params: Promise<{ type: string; id: string }> }) {
  const { type, id } = await params;
  const at = isId(id) ? await read<{ type: string; id: string } | null>('com_page', { p_type: type, p_id: id }) : null;
  if (!at || !(at.type in PATHS)) notFound();
  redirect(`/contracts/${PATHS[at.type]}${at.id}${ANCHORS[type] && at.type !== type ? `#${ANCHORS[type]}-${id}` : ''}`);
}
