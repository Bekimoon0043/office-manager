'use client';

import type { SupabaseClient } from '@supabase/supabase-js';
import { cookieOptions } from './cookies';

let client: Promise<SupabaseClient> | undefined;

/**
 * Browser client: used only for file transfer to storage and the inbox live update. The library is
 * a quarter of the code of a page, so it is fetched when one of the two is needed.
 */
export function browserClient(): Promise<SupabaseClient> {
  client ??= import('@supabase/ssr').then(({ createBrowserClient }) => createBrowserClient(
    process.env.NEXT_PUBLIC_SUPABASE_URL!,
    (process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY || process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY)!,
    { cookieOptions },
  ) as unknown as SupabaseClient).catch((e) => { client = undefined; throw e; });
  return client;
}
