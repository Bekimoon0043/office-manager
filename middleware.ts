import { createServerClient } from '@supabase/ssr';
import { NextResponse, type NextRequest } from 'next/server';
import { contentPolicy } from '@/lib/content-policy';
import { cookieOptions } from '@/lib/supabase/cookies';

const PUBLIC_PATHS = ['/login', '/auth', '/healthz', '/api/mobile', '/manifest.webmanifest', '/sw.js', '/icon'];

export async function middleware(request: NextRequest) {
  const path = request.nextUrl.pathname;
  if (path === '/healthz') return NextResponse.next();
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const key = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY || process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;
  const policy = contentPolicy(btoa(crypto.randomUUID()), url, process.env.NODE_ENV === 'development');
  const pass = () => {
    const headers = new Headers(request.headers);
    // Next.js reads the mark for its own scripts from here. getMe() needs the address to come back after the code entry.
    headers.set('Content-Security-Policy', policy);
    headers.set('x-path', path + request.nextUrl.search);
    const r = NextResponse.next({ request: { headers } });
    r.headers.set('Content-Security-Policy', policy);
    return r;
  };
  let response = pass();
  if (!url || !key) return response; // the pages report the missing configuration

  const supabase = createServerClient(url, key, {
    cookieOptions,
    cookies: {
      getAll() {
        return request.cookies.getAll();
      },
      setAll(cookiesToSet) {
        for (const { name, value } of cookiesToSet) request.cookies.set(name, value);
        response = pass();
        for (const { name, value, options } of cookiesToSet) response.cookies.set(name, value, options);
      },
    },
  });

  // Checks the signature of the session and refreshes it when needed. With the signing keys of a current Supabase
  // project this needs no question to the auth server; with the older shared secret it asks there. What the person
  // may see, and whether the second step is still missing, is decided by the database on every read (getMe).
  const { data } = await supabase.auth.getClaims();
  const signedIn = Boolean(data?.claims);

  const go = (to: string) => {
    const r = NextResponse.redirect(new URL(to, request.url));
    // a refreshed or ended session must not be lost on the way
    for (const c of response.cookies.getAll()) r.cookies.set(c);
    return r;
  };
  const isPublic = PUBLIC_PATHS.some((p) => path === p || path.startsWith(p + '/') || path.startsWith(p + '.'));
  if (!signedIn && !isPublic) return go(path === '/' ? '/login' : `/login?next=${encodeURIComponent(path + request.nextUrl.search)}`);
  // "ended": the database refused this session, so the sign-in page must open instead of sending the person round
  if (signedIn && path === '/login' && !request.nextUrl.searchParams.has('ended')) return go('/');
  return response;
}

export const config = {
  matcher: ['/((?!_next/static|_next/image|favicon.ico|.*\\.(?:svg|png|jpg|jpeg|gif|webp|ico)$).*)'],
};
