import 'server-only';
import { cache } from 'react';
import { headers } from 'next/headers';
import { redirect } from 'next/navigation';
import { createClient } from '@/lib/supabase/server';

export type RoleGrant = {
  role: string;
  scope_type: 'company' | 'division' | 'project' | 'process';
  division_id: string | null;
  project_id: string | null;
  process_id: string | null;
};

export type Me = {
  person: {
    id: string; name: string; email: string | null; employee_ref: string | null; job_title: string | null;
    division_id: string | null; division: string | null;
  };
  roles: RoleGrant[];
  is_mgt: boolean; is_tec: boolean; is_fin: boolean; is_lead: boolean; is_pm: boolean; is_it: boolean; is_aud: boolean;
  unread: number;
  /** an authenticator app is set up for this login */
  two_step: boolean;
};

type WhoAmI = (Me & { registered?: boolean }) | { person: null; registered: boolean; needs_code?: boolean };

/** The signed-in person with roles and resolved authorities. One query per request: the database reads the login from the signed session itself. */
export const getMe = cache(async (): Promise<Me> => {
  const supabase = await createClient();
  const { data, error } = await supabase.rpc('whoami');
  if (error?.code === 'PGRST301' || error?.code === 'PGRST303' || error?.code === '42501') redirect('/login?ended=1'); // the database does not accept this session
  if (error) throw new Error(`Could not load your account: ${error.message}`);
  const who = data as WhoAmI;
  if (!who?.person) {
    if (!who?.needs_code) redirect('/auth/no-access');
    const from = (await headers()).get('x-path') ?? '/';
    redirect(from === '/' ? '/login/verify' : `/login/verify?next=${encodeURIComponent(from)}`);
  }
  return who as Me;
});

export function hasRole(me: Me, role: string): boolean {
  return me.roles.some((r) => r.role === role);
}

/** Call a read function of the database API as the signed-in person. */
export async function read<T>(fn: string, args?: Record<string, unknown>): Promise<T> {
  const supabase = await createClient();
  const { data, error } = await supabase.rpc(fn, args);
  if (error) {
    // P0001 carries a plain message written for the user (see app.fail)
    throw new Error(error.message);
  }
  return data as T;
}
