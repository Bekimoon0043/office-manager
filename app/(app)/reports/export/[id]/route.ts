import { createClient } from '@/lib/supabase/server';
import { toCsv } from '@/lib/csv';

export const dynamic = 'force-dynamic';

/** Downloads one recorded export. The database checks the person, the time limit and the access again. */
export async function GET(_: Request, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const gone = () => new Response('This export is no longer available. Go back and export again.', { status: 404, headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' } });
  if (!/^[0-9a-f-]{36}$/i.test(id)) return gone();
  const { data, error } = await (await createClient()).rpc('get_export', { p_id: id });
  const x = data as { head: Record<string, unknown>; rows: Array<Record<string, unknown>>; name: string } | null;
  if (error || !x) return gone();
  return new Response(toCsv(x.head, x.rows), { headers: { 'Content-Type': 'text/csv; charset=utf-8', 'Content-Disposition': `attachment; filename="${x.name.replace(/[^\w-]/g, '')}.csv"`, 'Cache-Control': 'private, no-store', 'X-Content-Type-Options': 'nosniff' } });
}
