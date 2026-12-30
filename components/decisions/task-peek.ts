'use server';

import type { EvidenceDoc } from '@/lib/types';
import { createClient } from '@/lib/supabase/server';

export type TaskPeek = {
  next: string | null; holder: string | null; result: string | null; checklist: string | null; project: string | null; reviewer: string | null;
  hold: string | null; returned: string | null; submitted: { revision: number; at: string; by: string | null; summary: string; evidence: EvidenceDoc[] } | null;
};
type Detail = {
  task: { state: string; intended_result: string | null; acceptance_checklist: string | null; reviewer_name: string | null; project: { ref: string; name: string } | null };
  next: { text: string | null; holder_names: string | null };
  submissions: Array<{ revision_no: number; submitted_at: string; submitted_by_name: string | null; summary: string; decision_reason: string | null; failed_criteria: string | null; evidence_docs: EvidenceDoc[] }>;
  blockers: Array<{ state: string; impact: string }>;
};

/** The next step and the last delivery of a task, for its opened row. The database decides what this reader may see. */
export async function peekTask(id: string): Promise<{ ok: true; peek: TaskPeek } | { ok: false; message: string }> {
  if (!/^[0-9a-f-]{36}$/i.test(id)) return { ok: false, message: 'This task is unavailable.' };
  const { data, error } = await (await createClient()).rpc('get_task', { p_id: id });
  if (error) return { ok: false, message: 'The details could not be loaded. Check your connection and try again.' };
  const d = data as Detail | null;
  if (!d) return { ok: false, message: 'This task is no longer available to you.' };
  const last = [...d.submissions].sort((a, b) => b.revision_no - a.revision_no)[0], t = d.task;
  return {
    ok: true,
    peek: {
      next: d.next.text, holder: d.next.holder_names, result: t.intended_result, checklist: t.acceptance_checklist, reviewer: t.reviewer_name,
      project: t.project ? `${t.project.ref} ${t.project.name}` : null,
      hold: t.state === 'blocked' ? d.blockers.find((b) => b.state === 'open')?.impact ?? null : null,
      returned: t.state === 'correction' ? last?.failed_criteria ?? last?.decision_reason ?? null : null,
      submitted: last ? { revision: last.revision_no, at: last.submitted_at, by: last.submitted_by_name, summary: last.summary, evidence: last.evidence_docs } : null,
    },
  };
}
