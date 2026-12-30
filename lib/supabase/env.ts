// Public Supabase settings. The service role key is never read here: see lib/supabase/admin.ts.
export function supabaseUrl(): string {
  const v = process.env.NEXT_PUBLIC_SUPABASE_URL;
  if (!v) throw new Error('NEXT_PUBLIC_SUPABASE_URL is not set. Copy .env.example to .env.local and fill it in.');
  return v;
}

/**
 * The public address, for links that leave the platform. Never taken from the request: a visitor can write any
 * host there and would receive somebody else's sign-in link on their own site.
 */
export function appUrl(): string {
  const v = process.env.NEXT_PUBLIC_APP_URL;
  if (!v) throw new Error('NEXT_PUBLIC_APP_URL is not set. See .env.example.');
  return v.replace(/\/$/, '');
}

export function supabaseKey(): string {
  const v = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY || process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;
  if (!v) {
    throw new Error('NEXT_PUBLIC_SUPABASE_ANON_KEY (or NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY) is not set. See .env.example.');
  }
  return v;
}
