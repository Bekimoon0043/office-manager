import { notFound, redirect } from 'next/navigation';
import { read } from '@/lib/core/queries';
import { isId } from '@/components/stock/shared';

/** A staff paper is shown in the staff file it belongs to. */
export default async function StaffPaperPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const person = isId(id) ? await read<string | null>('staff_paper_person', { p_id: id }) : null;
  if (!person) notFound();
  redirect(`/office/people/${person}#papers`);
}
