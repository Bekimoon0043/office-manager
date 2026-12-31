'use server';

import { revalidatePath } from 'next/cache';
import { getMe } from '@/lib/session';
import { createClient } from '@/lib/supabase/server';
import { changeSignInEmail, issueLink, removeAuthenticator, type LoginActor, type LoginLinkResult, type LoginResult } from '@/lib/core/logins';

const actor = async (): Promise<LoginActor> => {
  const me = await getMe();
  return { client: await createClient(), personId: me.person.id, mayAdminister: me.is_mgt || me.is_it };
};

export async function issueLoginLink(personId: string): Promise<LoginLinkResult> {
  return issueLink(await actor(), personId);
}

export async function removeTwoStepFor(personId: string): Promise<LoginResult> {
  return removeAuthenticator(await actor(), personId);
}

export async function changeEmailFor(personId: string, email: string): Promise<LoginResult> {
  const result = await changeSignInEmail(await actor(), personId, email);
  revalidatePath('/admin/people');
  return result;
}
