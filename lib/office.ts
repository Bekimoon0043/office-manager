// Shapes returned by office_home, office_list, get_office_case, office_staff_file, office_people, office_setup and office_calendar.
import type { Option } from '@/components/action';
import type { Doc } from '@/lib/engineering';
import type { HistoryEvent } from '@/lib/types';

export type Kind = 'leave' | 'hiring' | 'onboarding' | 'probation' | 'transfer' | 'departure' | 'correction' | 'letter_in' | 'letter_out' | 'meeting' | 'notice' | 'travel' | 'supplies' | 'support' | 'errand' | 'duty';
export const KINDS: Record<Kind, string> = {
  leave: 'Absence', hiring: 'New position', onboarding: 'New employee', probation: 'First review', transfer: 'Move', departure: 'Departure', correction: 'Record correction', letter_in: 'Letter received', letter_out: 'Letter to send', meeting: 'Meeting', notice: 'Notice', travel: 'Trip', supplies: 'Supplies', support: 'IT request', errand: 'Outside visit', duty: 'Regular duty',
};
export const PARTS: Record<string, string> = { full: 'Full days', morning: 'Morning only', afternoon: 'Afternoon only', hours: 'Some hours' };
export const DUTY_KINDS: Record<string, string> = {
  task: 'Work', review: 'Review', decision: 'Decision', renewal: 'Renewal', case: 'Office case', process: 'Company process', project: 'Project', order: 'Order', asset: 'Tool or equipment', asset_case: 'Stock problem', place: 'Storage place', original: 'Original document', advance: 'Advance', claim: 'Expense',
};
export const PLANS: Record<string, string> = { moved: 'Moved to', stand_in: 'Stand-in', waits: 'Waits until the return' };
export const PAPER_KINDS: Record<string, string> = { agreement: 'Employment agreement', identity: 'Identity document', certificate: 'Certificate or permit', contact: 'Contact details', change: 'Agreed change', other: 'Other' };
export const SUPPORT_TYPES: Record<string, string> = { login: 'Login or password', device: 'Computer or phone', program: 'Program', network: 'Internet or printer', security: 'Something looks unsafe', other: 'Other' };
export const MOVE_KINDS: Record<string, string> = { opening: 'Opening balance', addition: 'Added', adjustment: 'Corrected', reserve: 'Reserved', release: 'Released', use: 'Taken' };
export const STAGES: Record<string, string> = { received: 'Received', interview: 'Interview planned', shortlist: 'Shortlisted', selected: 'Selected', not_selected: 'Not selected', withdrawn: 'Withdrawn', appointed: 'Appointed' };
export const EVERY: Record<string, string> = { week: 'Every week', month: 'Every month', quarter: 'Every quarter', year: 'Every year' };
export const WEEKDAYS = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
export const ENTRY_KINDS: Record<string, string> = { holiday: 'Office closed', meeting: 'Meeting', away: 'Away', trip: 'Trip', visit: 'Office visit', follow_up: 'Follow up', due: 'Due', duty: 'Regular duty' };

export type Can = Record<'mgt' | 'lead' | 'doc' | 'store' | 'it' | 'acc' | 'rev' | 'proc' | 'process' | 'team', boolean>;
export type CaseCan = Can & Record<'leads' | 'owner' | 'backup' | 'requester' | 'subject' | 'supervises' | 'process_owner', boolean>;
export type Brief = { id: string; ref: string; kind: Kind; title: string; state: string; owner: string | null; due_at: string | null; overdue: boolean; step: string; opened_at: string; closed_at: string | null; outcome: string | null };
export type Balance = { type_id: string; code: string; name: string; unit: 'day' | 'hour'; entitled: number; used: number; reserved: number; available: number; known: boolean; asked: number };
export type Next = { rank: number; type: string; id: string; ref: string; title: string; action: string; due_at: string | null; since: string };
export type Home = {
  can: Can; balances: Balance[]; types: Array<Option & { unit: string; half_days: boolean; needs_paper: boolean }>; next: Next[]; mine: Brief[]; open_cover: Array<Brief & { uncovered: number }>; counts: Partial<Record<Kind, number>>;
  away: Array<{ name: string; starts_on: string; ends_on: string | null; part: string; cover: string | null }>;
};
export type Cover = { kind: string; subject_id: string; ref: string | null; title: string; due_at: string | null; href_type: string; held: boolean; settled: boolean; relevant: boolean; plan: string | null; person_id: string | null; person: string | null; note: string | null; accepted_at: string | null; declined_note: string | null; readable: boolean };
export type Track = { id: string; code: string; title: string; state: string; note: string | null; by: string | null; at: string | null; mine: boolean; role: string; waiting_on: string | null; blockers: Array<{ type?: string; id?: string; ref?: string; title: string }> };
export type Note = { id: string; kind: string; text: string; data: Record<string, unknown>; by: string | null; at: string; document: Doc | null };
export type Candidate = { id: string; ref: string; name: string; stage: string; reason: string | null; contact: string | null; source: string | null; private_note: string | null; person_id: string | null; interviews: Array<{ id: string; person: string; mine: boolean; at: string; place: string | null; criteria: string; advice: string | null; feedback: string | null; answered_at: string | null }> };
export type OfficeCase = Brief & {
  reach: 'whole' | 'own' | 'part' | 'cover'; me: string; next_check_at: string | null; project: { id: string; name: string } | null; process: string | null; person_id: string | null; person: string | null; requester: string | null; requester_id: string | null; owner_id: string | null; backup_id: string | null; backup: string | null; division: string | null; division_id: string | null;
  can: CaseCan; parent: Brief | null; children: Brief[]; details?: Record<string, unknown>; private?: Record<string, unknown>; names?: Record<string, string>; files?: Array<Doc & { purpose: string; by: string | null; at: string; candidate_id: string | null }>; notes?: Note[]; requests?: Array<{ id: string; state: string; action: string }>; history?: HistoryEvent[];
  covers?: Array<Cover & { id?: string; mine?: boolean }>; uncovered?: number; tracks?: Track[]; advances?: Array<{ id: string; ref: string; currency: string; balance: number }>; person_status?: string; papers?: Array<{ ref: string; title: string; state: string }>;
  leave?: { starts_on: string; ends_on: string | null; part: string; from_time: string | null; to_time: string | null; amount: number | null; urgent: boolean; approved_at: string | null; posted_at: string | null; place: string | null; substitute: string | null; substitute_id: string | null; type_id?: string | null; type?: string | null; unit?: string | null; balance?: Balance & { needed: boolean } }; types?: Option[];
  candidates?: Candidate[]; attendees?: Array<{ id: string; name: string; answer: string | null; note: string | null; present: boolean | null }>; tasks?: Array<{ id: string; ref: string; title: string; state: string; readable: boolean }>;
  receipt?: { acknowledged_at: string | null; withdrawn_at: string | null; due_at: string | null; question: string | null; answer: string | null } | null; replaces?: string | null; receipts?: Array<{ person_id: string; name: string; at: string | null; withdrawn: boolean; due_at: string | null; question: string | null; answer: string | null }>;
  money?: Array<{ type: string; id: string | null; ref: string; text: string; settled: boolean }>; choices?: Option[];
  item?: string | null; issue_ref?: string | null; free?: Array<{ location: string; free: number }>; batches?: Option[]; waiting?: number | null;
  trips?: Array<{ id: string; ref: string; office: string; at: string; by: string; outcome: string; share: number | null; total: number | null; currency: string | null; expense: string | null; expense_state: string | null; cases: number }>; spent?: number; visit_cases?: Option[]; my_advances?: Option[];
};
export type Paper = { id: string; ref: string; kind: string; title: string; state: string; due_on: string | null; expires_on: string | null; notice_days: number | null; basis: string | null; note: string | null; verified_by: string | null; verified_at: string | null; mine: boolean; document: Doc | null };
export type StaffFile = {
  id: string; ref: string | null; name: string; status: string; job_title: string | null; phone: string | null; email: string | null; division: string | null; division_id: string | null; location: string | null; starts_on: string | null; started_on: string | null; ended_at: string | null; access_ends_at: string | null; supervisor_id: string | null; supervisor: string | null; me: boolean; can: Can; full: boolean;
  roles: Array<{ role: string; scope: string; name: string | null; until: string | null }>; papers: Paper[] | null; balances: Balance[] | null; moves: Array<{ at: string; on: string; type: string; unit: string; kind: string; amount: number; basis: string; by: string | null }> | null; cases: Brief[]; duties: Array<{ kind: string; ref: string | null; title: string; due_at: string | null }> | null; types: Option[];
};
export type PersonRow = { id: string; ref: string | null; name: string; status: string; job_title: string | null; division: string | null; supervisor: string | null; away: boolean; missing: number | null; to_check: number | null };
export type LeaveType = { id: string; code: string; name: string; unit: string; count_basis: string; half_days: boolean; day_hours: number | null; needs_balance: boolean; needs_paper: boolean; source: string; state: string; version: number; proposed_name: string | null; mine: boolean; document: Doc | null };
export type Schedule = { id: string; ref: string; title: string; process: string; owner: string; owner_id: string; backup: string | null; steps: string; every: string; day: number; month: number | null; notice_days: number; needs_paper: boolean; state: string; decide: boolean; next: string | null };
export type Setup = { can: Can; holidays: Array<{ day: string; name: string | null }>; types: LeaveType[]; schedules: Schedule[]; processes: Array<{ id: string; code: string; name: string; owner_id: string | null; backup_id: string | null; owner: string | null; backup: string | null; mine: boolean }> };
export type Entry = { kind: string; day: string; last_day?: string | null; at?: string | null; until?: string | null; title: string; note: string | null; type?: string; id?: string };
