'use server';

import { revalidatePath } from 'next/cache';
import { createClient } from '@/lib/supabase/server';

export type CommandResult =
  | ({ ok: true; replayed?: boolean } & Record<string, unknown>)
  | { ok: false; code: string; message: string };

const OPERATION = /^[a-z]+\.[a-z_]+$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

/** The application command gateway; authorization and audit remain in public.command(). */
export async function runCommand(operation: string, payload: Record<string, unknown>, commandId: string): Promise<CommandResult> {
  if (!OPERATION.test(operation) || !UUID.test(commandId)) {
    return { ok: false, code: 'invalid_input', message: 'The request was malformed.' };
  }
  const supabase = await createClient();
  const { data, error } = await supabase.rpc('command', {
    p_command_id: commandId, p_operation: operation, p_payload: payload ?? {},
  });
  if (error) {
    console.error('command failed', operation, error.code, error.message);
    return { ok: false, code: 'unavailable', message: 'The action could not be completed. Nothing was changed. Check your connection and try again.' };
  }
  const result = data as CommandResult;
  if (result.ok) revalidatePath('/', 'layout');
  return result;
}

export async function viewFile(fileId: string): Promise<{ ok: true; url: string } | { ok: false; message: string }> {
  if (!UUID.test(fileId)) return { ok: false, message: 'This item is unavailable.' };
  const supabase = await createClient();
  const { data, error } = await supabase.rpc('open_file', { p_file: fileId });
  const result = data as { ok: boolean; bucket?: string; path?: string; message?: string } | null;
  if (error || !result?.ok || !result.bucket || !result.path) return { ok: false, message: result?.message ?? 'This item is unavailable.' };
  const signed = await supabase.storage.from(result.bucket).createSignedUrl(result.path, 60);
  if (signed.error || !signed.data?.signedUrl) return { ok: false, message: 'The file could not be opened. Try again.' };
  return { ok: true, url: signed.data.signedUrl };
}

export async function openFile(fileId: string): Promise<{ ok: true; url: string; filename: string } | { ok: false; message: string }> {
  if (!UUID.test(fileId)) return { ok: false, message: 'This item is unavailable.' };
  const supabase = await createClient();
  const { data, error } = await supabase.rpc('open_file', { p_file: fileId });
  const result = data as { ok: boolean; bucket?: string; path?: string; filename?: string; message?: string } | null;
  if (error || !result?.ok || !result.bucket || !result.path) return { ok: false, message: result?.message ?? 'This item is unavailable.' };
  const signed = await supabase.storage.from(result.bucket).createSignedUrl(result.path, 60, { download: result.filename ?? true });
  if (signed.error || !signed.data?.signedUrl) return { ok: false, message: 'The file could not be opened. Try again.' };
  return { ok: true, url: signed.data.signedUrl, filename: result.filename ?? 'file' };
}
