import { NextResponse, type NextRequest } from 'next/server';
import { getMe } from '@/lib/session';
import { createAdminClient } from '@/lib/supabase/admin';
import { appUrl, supabaseUrl } from '@/lib/supabase/env';

export const dynamic = 'force-dynamic';

const back = (why: string) => NextResponse.redirect(`${appUrl()}/admin?backup=${why}`, 303);

/** Sends the whole platform as one file to the computer of a manager. The data service makes it. */
export async function POST(request: NextRequest) {
  const from = request.headers.get('origin');
  if (from && from !== new URL(appUrl()).origin) return back('refused');
  const me = await getMe();
  if (!me.is_mgt) return back('refused');
  // recorded and announced first: no copy may leave without its trace
  const noted = await createAdminClient().rpc('admin_note_backup', { p_actor: me.person.id });
  if (noted.error) return back('failed');
  const made = await fetch(`${supabaseUrl()}/backup`, {
    method: 'POST', cache: 'no-store', signal: request.signal, headers: { Authorization: `Bearer ${process.env.SUPABASE_SERVICE_ROLE_KEY}` },
  }).catch(() => null);
  if (!made?.ok || !made.body) return back(made?.status === 409 ? 'busy' : 'failed');
  return new NextResponse(made.body, {
    headers: { 'Content-Type': 'application/x-tar', 'Content-Disposition': `attachment; filename="luxurycon-backup-${new Date().toISOString().slice(0, 10)}.tar"`, 'Cache-Control': 'no-store' },
  });
}