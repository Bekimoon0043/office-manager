'use server';

import type { Approval, EvidenceDoc, Gate } from '@/lib/types';
import { peopleNames } from '@/lib/data';
import { requestFacts } from '@/components/home/facts';
import { createClient } from '@/lib/supabase/server';

export type DecisionPeek = {
  title: string; control: string | null; requestedBy: string | null; requestedAt: string; state: string;
  facts: Array<[string, string]>; summary: string | null; unresolved: string | null;
  gates: Array<Pick<Gate, 'id' | 'label' | 'requirement' | 'state' | 'waiting_on' | 'decided_by' | 'can_decide' | 'hold_reason'>>;
  /** null: this kind of request keeps its papers on the record */
  evidence: EvidenceDoc[] | null;
  subject: { type: string; id: string; name: string | null; ref: string | null } | null;
};

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** What a request asks, for a quick look from Home. The database decides what this reader may see. */
export async function peekDecision(id: string): Promise<{ ok: true; peek: DecisionPeek } | { ok: false; message: string }> {
  if (!UUID.test(id)) return { ok: false, message: 'This request is unavailable.' };
  const supabase = await createClient();
  const { data, error } = await supabase.rpc('get_approval', { p_id: id });
  if (error) return { ok: false, message: 'The details could not be loaded. Check your connection and try again.' };
  const a = data as Approval | null;
  if (!a) return { ok: false, message: 'This request is no longer available to you.' };
  const sub = a.subject?.submission;
  return {
    ok: true,
    peek: {
      title: a.request.title, control: a.request.action?.control ?? null, requestedBy: a.request.requested_by, requestedAt: a.request.requested_at, state: a.request.state,
      facts: requestFacts(a, await peopleNames()), summary: sub?.summary ?? null, unresolved: sub?.unresolved_exceptions ?? null,
      gates: a.gates.map((g) => ({ id: g.id, label: g.label, requirement: g.requirement, state: g.state, waiting_on: g.waiting_on, decided_by: g.decided_by, can_decide: g.can_decide, hold_reason: g.hold_reason })),
      evidence: sub?.evidence ?? null,
      subject: a.subject ? { type: a.subject.type, id: a.subject.id, name: a.subject.name ?? null, ref: a.subject.ref ?? null } : null,
    },
  };
}
