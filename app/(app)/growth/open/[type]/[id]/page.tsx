import { notFound, redirect } from 'next/navigation';
import { read } from '@/lib/core/queries';
import { isId } from '@/components/stock/shared';

/** Opens a record that lives inside another one, on the page of that record. */
export default async function OpenGrowthRecord({ params }: { params: Promise<{ type: string; id: string }> }) {
  const { type, id } = await params;
  const at = isId(id) ? await read<string | null>('growth_locate', { p_type: type, p_id: id }) : null;
  if (!at) notFound();
  redirect(`${at}#${id}`);
}
