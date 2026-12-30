import 'server-only';
import { createClient } from '@/lib/supabase/server';
import { roleText } from '@/lib/labels';
import { FIELD_HINT, fieldLabel } from '@/lib/forms/guide';
import type { CheckField } from '@/lib/forms/checks';
import type { WordForm } from '@/lib/forms/word';

export type FormDef = {
  id: string; code: string; title: string; grp: string; volume: number | null; control: string | null; initiator: string; review: string; entry_mode: 'native' | 'generic' | 'system' | 'disabled'; native_path: string | null;
  register_code: string | null; fields: CheckField[]; checks: string[]; filing_classes: { short_code: string; label: string; contents: string | null; coordinating_role: string | null } | null; registers: { code: string; name: string; guard: string | null } | null;
};

const COLUMNS = 'id, code, title, grp, volume, control, initiator, review, entry_mode, native_path, register_code, fields, checks, filing_classes(short_code, label, contents, coordinating_role), registers(code, name, guard)';

/** The definitions of the form catalogue. Access is checked by the database, as for every read. */
export async function formDefinitions(by: { id?: string; group?: string } = {}): Promise<FormDef[]> {
  let q = (await createClient()).from('form_definitions').select(COLUMNS).order('id');
  if (by.id) q = q.eq('id', by.id);
  if (by.group) q = q.eq('grp', by.group);
  const { data, error } = await q;
  if (error) throw new Error(error.message);
  return (data ?? []) as unknown as FormDef[];
}

export const toWord = (d: FormDef): WordForm => ({
  code: d.code, title: d.title, grp: d.grp, startedBy: roleText(d.initiator), reviewedBy: roleText(d.review), control: d.control,
  filing: d.filing_classes ? `${d.filing_classes.short_code} ${d.filing_classes.label}` : null,
  fields: d.fields.map((f) => ({ label: fieldLabel(f.label), type: f.type, required: f.required, hint: FIELD_HINT[f.type], choices: f.choices })),
});
