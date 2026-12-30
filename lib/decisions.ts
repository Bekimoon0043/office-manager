import type { Approval, EvidenceDoc } from '@/lib/types';
import { createClient } from '@/lib/supabase/server';
import { subjectHref } from '@/lib/labels';

type Ranked = { mine?: boolean; due: string | null; ref: string | null };

/** The one order of requests, on Home, the Dashboard and the desk: mine first, then by review target (so late ones lead), then by reference. */
export function compareDecisions(a: Ranked, b: Ranked): number {
  const at = (x: Ranked) => (x.due ? Date.parse(x.due) : Infinity);
  const da = at(a), db = at(b);
  return Number(b.mine ?? true) - Number(a.mine ?? true) || (da === db ? 0 : da - db) || (a.ref ?? '').localeCompare(b.ref ?? '');
}

/** Some requests are decided beside the goods, the figures or the two papers they concern. The address of that record, or null. */
export function decidedAt(type: string | null | undefined, id: string | null | undefined): string | null {
  if (!type || !id) return null;
  if (type === 'renewal_case') return `/renewals/cases/${id}`;
  return ['submittal', 'defect', 'office_case'].includes(type) || /^(stock|buy|com)_/.test(type) ? subjectHref(type, id) : null;
}

/** Straight to the place where a request is decided, without passing the general page. */
export const requestHref = (r: { id: string; subject_type?: string | null; subject_id?: string | null }) => decidedAt(r.subject_type, r.subject_id) ?? `/approvals/${r.id}`;

/** The address of every open request this reader may see. One that is missing opens through the general page. */
export async function openRequestHrefs(): Promise<(id: string) => string> {
  const { data } = await (await createClient()).from('approval_requests').select('id, subject_type, subject_id').eq('state', 'open').limit(1000);
  const known = new Map((data ?? []).map((r) => [r.id as string, requestHref(r as { id: string; subject_type: string; subject_id: string })]));
  return (id) => known.get(id) ?? `/approvals/${id}`;
}

const uuid = (x: unknown): x is string => typeof x === 'string' && /^[0-9a-f]{8}-[0-9a-f-]{27}$/i.test(x);

/** The papers a request names itself: the delivered evidence, the revision to decide, and documents in the request. closed: how many it names that this reader may not open. */
export async function papersOf(a: Approval): Promise<{ papers: EvidenceDoc[]; closed: number }> {
  const given = a.subject?.submission?.evidence ?? [];
  const supabase = await createClient();
  const revisions = new Set<string>(), documents = new Set<string>();
  for (const [k, v] of Object.entries({ ...a.payload, ...(a.subject?.type === 'document' ? { revision_id: a.subject.revision_id } : {}) })) {
    if (!uuid(v)) continue;
    if (k.endsWith('revision_id')) revisions.add(v);
    else if (k.endsWith('document_id')) documents.add(v);
  }
  if (a.subject?.type === 'submittal') {
    const { data } = await supabase.from('submittals').select('data_revision_id').eq('id', a.subject.id).maybeSingle();
    if (uuid(data?.data_revision_id)) revisions.add(data.data_revision_id);
  }
  for (const e of given) revisions.delete(e.revision_id);
  type Rev = { id: string; label: string | null; document_id: string };
  type Doc = { id: string; ref: string; title: string; current_revision_id: string | null };
  const named = revisions.size ? await supabase.from('document_revisions').select('id, label, document_id').in('id', [...revisions]) : { data: [], error: null };
  if (named.error) throw new Error(named.error.message);
  const revs = (named.data ?? []) as Rev[], ids = [...new Set([...revs.map((r) => r.document_id), ...documents])];
  const read = ids.length ? await supabase.from('documents').select('id, ref, title, current_revision_id').in('id', ids) : { data: [], error: null };
  if (read.error) throw new Error(read.error.message);
  const docs = new Map(((read.data ?? []) as Doc[]).map((d) => [d.id, d]));
  const found = revs.flatMap((r): EvidenceDoc[] => { const d = docs.get(r.document_id); return d ? [{ document_id: d.id, ref: d.ref, title: d.title, revision_id: r.id, label: r.label }] : []; });
  const seen = new Set([...given, ...found].map((e) => e.document_id));
  const readable = [...documents].flatMap((id) => docs.get(id) ?? []);
  const current = readable.filter((d) => d.current_revision_id && !seen.has(d.id)).map((d): EvidenceDoc => ({ document_id: d.id, ref: d.ref, title: d.title, revision_id: d.current_revision_id!, label: null }));
  return { papers: [...given, ...found, ...current], closed: revisions.size - found.length + documents.size - readable.length };
}
