import { redirect } from 'next/navigation';
import type { NextRequest } from 'next/server';
import { safePath } from '@/lib/safe-path';
import { createClient } from '@/lib/supabase/server';

// Return address of an emailed link that carries an authorization code (password reset by email).
// The redirects name only the path: behind the proxy of the host the server does not know its public address.
export async function GET(request: NextRequest) {
  const code = request.nextUrl.searchParams.get('code');
  const error = code ? (await (await createClient()).auth.exchangeCodeForSession(code)).error : true;
  redirect(error ? '/login?error=link' : safePath(request.nextUrl.searchParams.get('next')));
}
