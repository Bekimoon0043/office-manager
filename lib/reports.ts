// What the reporting functions of the database return.
export type Fields = Record<string, unknown>;
export type DayState = { on: string; state: string; expected: number | null; published: number | null; on_time: number | null; complete: number | null; first_state: string | null };
export type NextAction = { text: string; holder: string | null; due_at: string | null };
export type ReportLine = {
  id: string; scope: 'project' | 'process' | 'case'; case_type: string | null; ref: string | null; title: string | null; project_id: string | null; produced: boolean; status: string | null; edition: number; inclusion: string | null; reviewer: string | null; reviewed_at: string | null; mine_to_review: boolean;
  accepted: number | null; planned: number | null; missing: string[] | null; next: NextAction | null; stage: string | null; state: string | null; late: boolean | null; disputed: boolean;
};
export type PaperLine = { id: string; family: Family; on: string; from: string; edition: number; project: string | null; project_name: string | null; gap: number | null; gain: number | null; rows: number | null };
export type Family = 'R04' | 'R05' | 'R05M' | 'R06' | 'R07';
export type ReportsHome = { date: string; today: string; cutoff_at: string; publish_by: string; days: DayState[]; reports: ReportLine[]; papers: PaperLine[]; can: { runs: boolean; restore: boolean; money: boolean; overview: boolean } };

export const FAMILIES: Record<Family, string> = { R04: 'Management brief', R05: 'Weekly review', R05M: 'Monthly review', R06: 'Money and supply', R07: 'Office work' };
export const CASE_TYPES: Record<string, string> = { renewal_case: 'Renewal', buy_request: 'Purchase request', task: 'Work case', office_case: 'Office case' };
export const INCLUSION: Record<string, string> = { opened: 'New this day', closed: 'Finished this day', opened_closed: 'Opened and finished this day', reopened: 'Reopened this day' };
export const GROUPS: Array<[string, string]> = [['coverage', 'Reports with a gap'], ['urgent', 'Deadlines'], ['technical', 'Technical decisions'], ['finance', 'Financial decisions'], ['supply', 'Deliveries and stock'], ['commercial', 'With the client'], ['project', 'Projects'], ['other', 'Other decisions']];

export type Link = { type: string; id: string; ref: string | null; title: string | null; holder?: string | null; why?: string | null; due_at?: string | null; late?: boolean | null; amount?: number | null; currency?: string | null };
export type BriefRow = Link & { group: string; project: string | null; action: string };
export type Queue = { opening: number; new: number; reopened: number; inbound: number; closed: number; declined: number; cancelled: number; outbound: number; closing: number; calculated: number; reconciled: boolean;
  movements?: Array<{ task_id: string; ref: string; what: string; other: string | null }>; items?: Array<{ type?: string; task_id: string; ref: string; title: string; state: string; owner: string | null; since: string; due_at: string | null; overdue: boolean | null }> };
export type Unavailable = { unavailable: true; last_good?: string | null; reason?: string };
export type FigureValue = { unit: string; numerator: number | null; denominator: number | null; value: number | null; missing: number; state: string };
export type FigureRow = { kind: string; id: string; ref: string | null; title: string | null; project_id: string | null; num: number | null; den: number | null; unit: string; state: string; note: string | null; at: string | null };
export type FigureCard = { id: string; name: string; unit: string; kind: string; balance: boolean; values: FigureValue[]; count: number; hidden: number; state: string; note: string | null; top: FigureRow[] | null };
export type FigureDetail = {
  definition: { id: string; name: string; calculation: string; source: string; guard: string; owner: string; kind: string; unit: string; is_balance: boolean; version: number }; from: string; to: string; basis: 'original' | 'latest'; read_at: string;
  figure: { values: FigureValue[]; rows: FigureRow[]; hidden: number; state: string; note?: string; days?: number | null; last?: string | null }; history: Array<{ on: string; value: number | null; numerator: number | null; denominator: number | null }> | null; can_export: boolean;
};

export type Evidence = {
  period_from: string; period_to: string; cutoff_at: string; carried: number; roles: string[];
  totals: { due: number; excluded: number; unresolved: number; eligible: number; on_time: number; late: number; missing: number; submitted: number; reviewed: number; accepted_first: number; waiting_review: number; blocked_minutes: number; holds_waiting: number; provisional: boolean; on_time_pct: number | null; first_pass_pct: number | null };
  decisions: { count: number; hours: number | null; waiting: number }; reviews_done: { count: number; hours: number | null };
  rows: EvidenceRow[];
};
export type EvidenceRow = {
  task_id: string; ref: string; title: string; project: string | null; held_from: string; original_due_at: string; due_at: string; submitted_at: string | null; class: string; why: string | null; carried: boolean; first_review: string | null; review_note: string | null; decided_at: string | null; reviewer: string | null;
  work_minutes: number; blocked_minutes: number; review_minutes: number | null; holds_waiting: number;
  due_changes: Array<{ at: string; by: string | null; from: string | null; to: string; reason: string | null; after_due: boolean | null }>;
  holds: Array<{ id: string; impact: string; from: string; to: string | null; state: string; checked_by: string | null; note: string | null }>; holders: Array<{ person: string | null; from: string }>;
};
export type ReviewBrief = { id: string; ref: string; person: string; manager: string; from: string; to: string; state: string; respond_by: string | null; responded_at: string | null; recheck: boolean; next_review_on: string | null; open_challenges: number };
export type Standard = { id: string; ref: string; person_id: string; person: string; period_from: string; period_to: string; role_label: string; expectations: string; evidence: string; context: string | null; set_by_name: string; set_at: string; accepted_at: string | null; comment: string | null; mine: boolean; set_late: boolean };
