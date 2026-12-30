import type { HistoryEvent } from '@/lib/types';
import type { Doc } from '@/lib/engineering';

type Flags<K extends string> = Record<K, boolean>;
export type Control = { process: string; source: string; kind: 'before' | 'platform' | 'continuity'; from_at: string; until_at?: string | null; by?: string | null; reason?: string | null; release?: string; test?: boolean };
export type ReleaseBrief = { id: string; ref: string; title: string; state: string; build: string; starts_at: string | null; live_at: string | null; coordinator: string; open_points: number | null };
export type RolloutHome = { releases: ReleaseBrief[]; can_open: boolean };

export type CheckKind = 'batch' | 'test' | 'exercise' | 'policy' | 'cutover' | 'follow' | 'gate';
export type Check = {
  id: string; code: string; kind: CheckKind; title: string; detail: string; expect: string; included: boolean; reason: string | null; route: string | null; excluded_by: string | null; agreed_by: string | null;
  owner: string | null; owner_id: string | null; due_at: string | null; version: number; state: string; evidence: string | null; document: Doc | null; happened_at: string | null; done_by: string | null; done_at: string | null;
  checker: string | null; checked_at: string | null; check_note: string | null; choice: string | null; attempts: number | null; can: Flags<'done' | 'check' | 'leave_out' | 'include' | 'agree'>;
};
export type DefectBrief = { id: string; ref: string; title: string; severity: string; state: string; holder: string | null; next_review_at: string; until: string | null };
export type Counts = Record<'rows' | 'loaded' | 'same' | 'omitted' | 'held' | 'ready' | 'new', number>;
export type LoadBrief = { id: string; ref: string; batch: string; code: string; source: string; state: string; content: string; counts: Counts; owner: string; reviewer: string; open: boolean; at: string };
export type Release = {
  release: {
    id: string; ref: string; title: string; scope: string; restrictions: string | null; stop_conditions: string | null; build: string; database_version: string | null; configuration: string | null; dataset: string | null; revision: number;
    coordinator_id: string; backup_id: string; support_id: string | null; support_backup_id: string | null; stopper_id: string | null; continuity_id: string | null; coordinator: string; backup: string; support: string | null; support_backup: string | null; stopper: string | null; continuity: string | null;
    monitoring: string | null; next_review_at: string | null; starts_at: string | null; meeting_at: string | null; resume_by: string | null; margin_minutes: number; latest_safe: string | null; state: string; live_at: string | null; closed_at: string | null; close_note: string | null;
  };
  blocks: Record<string, string[]>; team: boolean; items: Check[]; loads: LoadBrief[]; defects: DefectBrief[]; controls: Control[];
  processes: Array<{ id: string; name: string; included: boolean; owner: string | null; backup: string | null; owner_id: string | null; backup_id: string | null; old_source: string; new_source: string | null; reason: string | null; proposed_by: string; agreed_by: string | null; can_agree: boolean }>;
  trainees: Array<{ id: string; person: string; part: string; is_backup: boolean; mine: boolean; results: Array<{ on: string; exercise: string; unaided: boolean; passed: boolean; gaps: string | null; retrain_on: string | null; observer: string; build: string }> }>;
  days: Array<{ id: string; on: string; working: boolean; compared: string; difference: string | null; source: string | null; owner: string | null; shows: string[]; by: string; resolution: string | null; resolved_by: string | null; can_explain: boolean }>;
  trial: { days: number; need: number; off_days: number; open: number; shows: string[] };
  recoveries: Array<{ id: string; incident_at: string; point_at: string; restored_at: string; lost: number; down: number; fallback: number; manifest: string; external: string; unresolved: string | null; document: Doc | null; by: string; confirmer: string; state: string; note: string | null; can_confirm: boolean }>;
  limits: { lost: number; down: number };
  log: Array<{ id: string; no: number; phase: string; at: string; what: string; authorizer: string; external: boolean; by: string; record: string | null; proof: string | null; settled_by: string | null; settled_at: string | null; own: boolean }>;
  stops: Array<{ id: string; stopped_at: string; by: string; scope: string; consequence: string; register: string; recovery: string; reopened_at: string | null; reopened_by: string | null; checks: string | null; uncertainty: string | null }>;
  decisions: Array<{ id: string; round: number; revision: number; mark: string; opened_by: string; opened_at: string; outcome: string | null; closed_at: string | null; note: string | null; open_points: number; votes: Array<{ person: string; choice: string; duty: string; note: string | null; at: string }> }>;
  can: Flags<'lead' | 'edit' | 'attempt' | 'import' | 'meeting' | 'vote' | 'start' | 'stop' | 'reopen' | 'close' | 'defect' | 'recovery' | 'log' | 'day' | 'train' | 'evidence'>;
  evidence_changed: boolean; history: HistoryEvent[];
};
export type Run = { id: string; attempt: number; revision: number; build: string; role: string; start: string; action: string; actual: string; outcome: string; refusal: string | null; evidence: string; document: Doc | null; carried: boolean; tester: string; at: string; reviewer: string; review: string; note: string | null; reviewed_at: string | null; can_review: boolean; defects: DefectBrief[] };
export type ItemPage = { release: { id: string; ref: string; title: string; revision: number; build: string; state: string }; item: Check; runs: Run[]; loads: LoadBrief[]; can: Flags<'attempt' | 'import' | 'defect'>; history: HistoryEvent[] };
export type DefectPage = {
  defect: { id: string; ref: string; title: string; severity: string; state: string; affected: string; role_used: string; expected: string; actual: string; impact: string; evidence: string | null; found_build: string; owner: string; owner_id: string; next_review_at: string; reporter: string; reported_at: string; fix_build: string | null; fix_note: string | null; recovered: string | null; fixer: string | null; fixed_at: string | null; verifier: string | null; retest_note: string | null; closer: string | null; closed_at: string | null; workaround: string | null; acceptor: string | null; accepted_until: string | null; same_as: { id: string; ref: string } | null };
  release: { id: string; ref: string; title: string; build: string; state: string }; test: { id: string; title: string; attempt: number } | null; joined: DefectBrief[]; others: Array<{ value: string; label: string }>;
  can: Flags<'fix' | 'retest' | 'tester' | 'install' | 'accept' | 'regrade' | 'join'>; history: HistoryEvent[];
};
export type FieldKind = { key: string; label: string; kind: 'text' | 'number' | 'date' | 'choice' | 'person' | 'division' | 'record'; required?: boolean; choices?: string[] };
export type ImportRow = { id: string; line: number; key: string; raw: Record<string, string>; corrections: Record<string, string>; state: string; problem: string | null; similar: Array<{ type: string; id: string; ref: string; title: string; open: boolean }> | null; open: boolean; decided: string | null; reason: string | null; by: string | null; target_type: string | null; target_id: string | null; target_ref: string | null; known: boolean };
export type ImportPage = {
  load: { id: string; ref: string; batch: string; target: string; content: string; source_system: string; location: string; period_from: string | null; period_until: string | null; extracted_at: string; cutoff_at: string; last_event: string | null; key_column: string; columns: string[]; mark: string; mapping: Record<string, string>; state: string; owner: string; reviewer: string; custodian: string; creator: string; loader: string | null; loaded_at: string | null; restore_point: string | null; sign_note: string | null; signed_at: string | null; cancel_note: string | null; document: Doc | null };
  release: { id: string; ref: string; title: string }; fields: FieldKind[]; counts: Counts; totals: Array<{ label?: string; column: string; by?: string; value?: string; expected: number; actual: number; unreadable: number; ok: boolean }>; blocks: string[]; rows: ImportRow[]; matching: number;
  aliases: Array<{ id: string; kind: string; value: string; label: string; state: string; by: string; decided_by: string | null; note: string | null; can_decide: boolean }>;
  tries: Array<{ id: number; made: number; failed: number; held: number; at: string; ms: number; slowest_ms: number; slowest_line: number | null; by: string; counts: boolean }>; need: number;
  can: Flags<'work' | 'settle' | 'rehearse' | 'sign' | 'load' | 'stop'>; history: HistoryEvent[];
};

type Words = Record<string, string>;
export const SEVERITY: Words = { S1: 'S1 Critical: loss, disclosure or a wrong commitment', S2: 'S2 Major: an essential step fails', S3: 'S3 Limited: a safe other way exists', S4: 'S4 Minor: wording or layout' };
export const SEVERITY_SHORT: Words = { S1: 'S1 Critical', S2: 'S2 Major', S3: 'S3 Limited', S4: 'S4 Minor' };
export const OUTCOME: Words = { pass: 'Passed', fail: 'Failed', blocked: 'Could not run' };
export const PARTS: Words = { employee: 'Employee', manager: 'Manager', engineer: 'Engineer or project manager', accountant: 'Accountant', processor: 'Processor', store: 'Store or holder of assets', support: 'AI officer or support' };
export const SHOWS: Words = { without_ai: 'One correct cycle without AI', phone: 'One interrupted phone submission', handover: 'One handover to another owner' };
export const CHOICE: Words = { continue: 'Continue', limit: 'Limit it', reverse: 'Go back to the earlier way', expand: 'Expand it' };
export const CONTENT: Words = { opening: 'Opening records', history: 'History', changes: 'Changes since the last extract' };
export const SOURCE_KIND: Words = { before: 'Earlier record', platform: 'This platform', continuity: 'Continuity register' };
export const TARGETS: Words = { people: 'People', suppliers: 'Suppliers', projects: 'Projects, as drafts', items: 'Stock items', renewals: 'Licenses and renewals', linked: 'Records already entered here' };
export const TARGETS_OF: Record<string, string[]> = { MB01: ['people'], MB02: ['projects', 'linked'], MB06: ['suppliers', 'linked'], MB07: ['items', 'linked'], MB09: ['renewals', 'linked'] };
