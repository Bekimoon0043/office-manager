// Shapes returned by the database read API (supabase/migrations/…000900_read_api.sql).
export type Gate = {
  id: string; seq: number; requirement: string; label: string | null; state: string; hold_reason: string | null;
  opened_at: string | null; due_at: string | null; decided_by: string | null; decided_at: string | null; reason: string | null;
  route_basis: string | null; on_behalf_of: string | null; waiting_on: string | null; can_decide: boolean; why_not: string | null;
};

export type EvidenceDoc = { document_id: string; ref: string; title: string; revision_id: string; label: string | null };

export type Approval = {
  request: {
    id: string; ref: string; action_code: string; title: string; state: string; subject_revision: number | null; attempt: number;
    requested_by: string | null; requested_at: string; closed_at: string | null; close_reason: string | null; project_id: string | null;
    action: { title: string; control: string; decision: string } | null;
  };
  payload: Record<string, unknown> | null;
  subject: (Record<string, unknown> & {
    type: string; id: string; ref?: string | null; name?: string | null;
    submission?: {
      id: string; revision: number; summary: string; unresolved_exceptions: string | null; quantity_claimed: number | null;
      fraction_claimed: number | null; submitted_at: string; evidence: EvidenceDoc[];
    } | null;
    unit?: string | null; acceptance_checklist?: string | null; owner?: string | null;
  }) | null;
  gates: Gate[];
};

export type HistoryEvent = {
  seq: number; at: string; actor: string | null; action: string; from: string | null; to: string | null; revision: number | null;
  reason: string | null; role: string | null; on_behalf_of: string | null; details: Record<string, unknown> | null;
};

export type NextStepInfo = { text: string | null; holder?: string | null; holder_names: string | null };
