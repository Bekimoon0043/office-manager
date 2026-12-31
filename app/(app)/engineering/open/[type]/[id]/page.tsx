import { notFound, redirect } from 'next/navigation';
import { read } from '@/lib/core/queries';

/** Opens a record that lives inside a project's technical file, at its own place on the page. */
export default async function OpenRecord({ params }: { params: Promise<{ type: string; id: string }> }) {
  const { type, id } = await params;
  const at = /^[0-9a-f-]{36}$/i.test(id) ? await read<{ project_id: string; view: string } | null>('engineering_locate', { p_type: type, p_id: id }) : null;
  if (!at) notFound();
  redirect(`/projects/${at.project_id}/engineering?view=${at.view}#${id}`);
}
