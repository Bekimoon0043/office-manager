// Liveness check for the Railway web service. It does not touch the database.
export const dynamic = 'force-dynamic';

export function GET() {
  return Response.json({ ok: true });
}
