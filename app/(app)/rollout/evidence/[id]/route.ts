import { read } from '@/lib/core/queries';

type Evidence = { round: number; evidence: { release: { ref: string } } } | null;

/** The exact evidence both managers looked at, to keep with the signed decision. The database decides who may have it. */
export async function GET(_: Request, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params, x = /^[0-9a-f-]{36}$/i.test(id) ? await read<Evidence>('release_evidence', { p_decision: id }) : null;
  if (!x) return new Response('This item is unavailable.', { status: 404 });
  return new Response(JSON.stringify(x, null, 2), { headers: { 'Content-Type': 'application/json; charset=utf-8', 'Content-Disposition': `attachment; filename="${x.evidence.release.ref.replace(/[^\w-]/g, '')}-decision-${x.round}.json"`, 'Cache-Control': 'private, no-store', 'X-Content-Type-Options': 'nosniff' } });
}
