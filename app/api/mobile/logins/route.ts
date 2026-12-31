import { NextResponse, type NextRequest } from 'next/server';
import { createClient } from '@supabase/supabase-js';
import { changeSignInEmail, issueLink, removeAuthenticator, type LoginActor } from '@/lib/core/logins';
import { supabaseKey, supabaseUrl } from '@/lib/supabase/env';
import type { Me } from '@/lib/session';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const answer = (body: Record<string, unknown>, status = 200) => NextResponse.json(body, { status, headers: { 'Cache-Control': 'no-store' } });

/**
 * Login administration for the phone app, which must never hold the service key. The session comes in the
 * Authorization header, never from a cookie, so another website cannot make a browser send it.
 */
export async function POST(request: NextRequest) {
  const token = /^Bearer (\S+)$/.exec(request.headers.get('authorization') ?? '')?.[1];
  if (!token) return answer({ ok: false, message: 'Sign in again.' }, 401);
  const body = await request.json().catch(() => null) as { action?: string; person_id?: string; email?: string } | null;
  if (!body || !UUID.test(body.person_id ?? '')) return answer({ ok: false, message: 'The request was malformed.' }, 400);

  const client = createClient(supabaseUrl(), supabaseKey(), {
    global: { headers: { Authorization: `Bearer ${token}` } }, auth: { autoRefreshToken: false, persistSession: false },
  });
  // the database checks the signature of the session, that the person is active, and the second step
  const { data, error } = await client.rpc('whoami');
  const me = data as Me | null;
  if (error || !me?.person) return answer({ ok: false, message: 'Sign in again.' }, 401);
  const actor: LoginActor = { client, personId: me.person.id, mayAdminister: me.is_mgt || me.is_it };

  switch (body.action) {
    case 'link': return answer(await issueLink(actor, body.person_id!));
    case 'remove_two_step': return answer(await removeAuthenticator(actor, body.person_id!));
    case 'change_email': return answer(await changeSignInEmail(actor, body.person_id!, String(body.email ?? '')));
    default: return answer({ ok: false, message: 'The request was malformed.' }, 400);
  }
}
