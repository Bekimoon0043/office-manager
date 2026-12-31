import { notFound, redirect } from 'next/navigation';
import { subjectHref } from '@/lib/labels';
import { read } from '@/lib/core/queries';
import { isId } from '@/components/stock/shared';

const DIRECT = ['buy_request', 'buy_round', 'buy_order', 'buy_shipment', 'buy_supplier', 'buy_budget', 'buy_payment', 'buy_case'];

/** Opens an offer, change, charge or other part of a purchase on the page that shows it. */
export default async function OpenPurchase({ params }: { params: Promise<{ type: string; id: string }> }) {
  const { type, id } = await params;
  const at = isId(id) ? await read<{ type: string; id: string } | null>('buy_page', { p_type: type, p_id: id }) : null;
  const href = at && DIRECT.includes(at.type) ? subjectHref(at.type, at.id) : null;
  if (!href) notFound();
  redirect(href);
}
