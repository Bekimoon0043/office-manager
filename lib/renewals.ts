// Shapes returned by renewals_overview, get_renewal, get_renewal_case and custody_register.
import type { Approval, HistoryEvent } from '@/lib/types';

type Named = { value: string; label: string };
export type Eligible = { processors: Named[]; verifiers: Named[] };

export type CaseBrief = {
  id: string; ref: string; state: string; occurrence: 'renewal' | 'review'; cycle_date: string; deadline: string; processor: string | null; verifier: string | null;
  opened_at: string; closed_at: string | null; task_state: string | null; next_check_at: string | null; custody_open: boolean; fee_open: boolean;
};

export type RenewalItem = {
  id: string; ref: string; kind: string; title: string; issuing_office: string; state: string; deadline: string | null; expiry_date: string | null;
  non_expiring: boolean; prepare_on: string | null; days_left: number | null; processor: string | null; uncovered: boolean; source_state: string | null;
  case: CaseBrief | null;
};
export type RenewalsOverview = { today: string; can_register: boolean; eligible: Eligible; items: RenewalItem[] };

export type Source = {
  id: string; revision_no: number; case_id: string | null; entity_name: string | null; instrument_no: string | null; scope: string | null;
  effective_date: string | null; date_text: string | null; source_calendar: string; non_expiring: boolean; applicability: string | null;
  expiry_date: string | null; filing_deadline: string | null; next_review_on: string | null; lead_days: number; checklist: string | null;
  original_custody: string | null; note: string | null; state: string; missing: string | null; proposed_by_name: string | null; proposed_at: string;
  decided_by_name: string | null; decided_at: string | null; decision_note: string | null; document_revision_id: string | null;
  document: { id: string; ref: string; title: string } | null;
};

export type Original = {
  id: string; ref: string; title: string; document_id: string; status: string; holder: string | null; external_holder: string | null; custodian: string | null;
  storage_location: string | null; condition: string | null; originals_count: number; page_count: number | null; expected_return: string | null; overdue: boolean | null;
  actions: string[];
  movements: Array<{ id: number; action: string; at: string; by: string | null; to: string | null; purpose: string | null; condition: string | null; notes: string | null; expected_return: string | null; evidence_document_id: string | null }>;
};

export type RenewalDetail = {
  renewal: {
    id: string; ref: string; kind: string; title: string; issuing_office: string; site: string | null; state: string; deadline: string | null; prepare_on: string | null;
    days_left: number | null; fee_route: string | null; processor_id: string; backup_id: string | null; verifier_id: string; escalation_id: string | null;
    processor_name: string | null; backup_name: string | null; verifier_name: string | null; escalation_name: string | null;
    ended_at: string | null; ended_by_name: string | null; end_reason: string | null; project: { id: string; ref: string; name: string } | null;
  };
  verified: Source | null; open_source: Source | null; sources: Source[]; cases: CaseBrief[]; originals: Original[]; history: HistoryEvent[]; eligible: Eligible;
  can: Record<'edit' | 'verify' | 'open_case' | 'set_people' | 'deposit' | 'report_problem' | 'end', boolean>;
};

export type RenewalCaseDetail = {
  case: CaseBrief & {
    original_deadline: string; days_left: number | null; opened_via: string; opened_by_name: string | null; fee_state: 'none' | 'open' | 'settled'; fee_reference: string | null;
    processor_id: string | null; verifier_id: string | null; custody_checked_at: string | null; custody_checked_by_name: string | null; custody_note: string | null;
  };
  renewal: { id: string; ref: string; title: string; kind: string; issuing_office: string; fee_route: string | null; backup_id: string | null; backup_name: string | null; escalation_name: string | null };
  task: { id: string; ref: string; state: string; version: number; due_at: string; correction_due_at: string | null; overdue: boolean } | null;
  next: { text: string; holder_names: string | null };
  basis: Source | null; replacements: Source[];
  filings: Array<{ id: string; application_ref: string; filed_on: string; document_id: string; external_contact: string | null; required_response: string | null; next_check_at: string; recorded_by_name: string | null; recorded_at: string }>;
  visits: Array<{ id: string; office: string; purpose: string; scheduled_at: string; state: string; outcome: string | null; notes: string | null; document_id: string | null; recorded_by_name: string | null; recorded_at: string | null }>;
  originals: Original[]; review: Approval | null; history: HistoryEvent[]; eligible: Eligible;
  can: Record<'acknowledge' | 'work' | 'visit' | 'block' | 'handover' | 'assign' | 'link_fee' | 'settle_fee' | 'confirm_custody' | 'report_problem', boolean>;
};

export const KINDS: Record<string, string> = {
  license: 'License', permit: 'Permit', insurance: 'Insurance', guarantee: 'Guarantee', submission: 'Recurring submission', other: 'Other obligation',
};
export const CALENDARS: Record<string, string> = { gregorian: 'Gregorian', ethiopian: 'Ethiopian', other: 'Other' };
export const ORIGINAL_CUSTODY: Record<string, string> = {
  in_store: 'New original is in store', with_processor: 'New original is with the processor', kept_by_office: 'The office keeps the original',
  returned_and_replaced: 'Old original given back, new one received', electronic: 'Issued electronically, no paper original',
};
export const VISIT_OUTCOMES: Record<string, string> = {
  submitted: 'Submitted', collected: 'Collected', returned_for_correction: 'Returned for correction', office_unavailable: 'Office unavailable',
  further_appointment: 'Further appointment needed', cancelled: 'Visit cancelled',
};
export const PROBLEMS: Record<string, string> = {
  refused: 'The office refused the renewal', nonrenewal: 'We may not want to renew', not_applicable: 'The obligation may no longer apply', missing_original: 'The original is missing',
};
export const MOVEMENTS: Record<string, string> = {
  deposit: 'Deposited', scan: 'Scanned', check_out: 'Checked out', transfer: 'Transferred', return: 'Returned to store', loss: 'Reported lost',
};
export const asOptions = (m: Record<string, string>) => Object.entries(m).map(([value, label]) => ({ value, label }));

export function daysText(n: number | null): string {
  if (n === null) return 'No verified date';
  if (n === 0) return 'Due today';
  return n > 0 ? `${n} ${n === 1 ? 'day' : 'days'} left` : `${-n} ${n === -1 ? 'day' : 'days'} past`;
}
