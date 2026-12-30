import type { HistoryEvent } from '@/lib/types';
import type { Doc } from '@/lib/engineering';

export type Row = { type: 'ai_intake' | 'ai_job'; id: string; ref: string; title: string | null; kind: string | null; state: string; project: string | null; open: number | null; why: string | null; due_at: string | null; late: boolean | null; holder: string | null; urgent: boolean; mine?: boolean; result?: string | null };
export type Kind = { code: string; label: string };
export type AssistHome = { rows: Row[]; sent: Row[]; done: Row[]; kinds: Kind[]; paused: Array<{ code: string; name: string; manual: string }>; can: { settle: boolean; run: boolean } };
export type StoredFile = { id: string; name: string; size: number | null; mime: string | null };

export type Intake = {
  intake: { id: string; ref: string; state: string; submitted_by: string; owner: string | null; settled_by: string | null; settled_at: string | null; settle_note: string | null; channel: string; sender: string | null; note: string | null; question: string | null; project_id: string | null; project: string | null; kind: string | null; kind_code: string | null; sensitive: boolean; received_at: string; due_at: string | null };
  files: StoredFile[]; result: Doc | null; next: string | null;
  hints: { projects: Array<{ id: string; label: string }>; conflict: boolean; kind: string | null; private: boolean; same: Doc[]; same_hidden: boolean; older: Doc[]; twice: Array<{ id: string; ref: string }> } | null;
  places: Array<{ value: string; label: string; stage: string }>;
  kinds: Array<Kind & { active: string | null; proposal: string | null; company: string | null }>; can: { settle: boolean; answer: boolean; discard: boolean }; history: HistoryEvent[];
};

export type ReadField = { id: number | string; row: number; key: string; label: string; kind: 'text' | 'date' | 'number' | 'currency'; required: boolean; original: string | null; proposed: string | null; unit: string | null; page: number | null; doubt: string | null; final: string | null; state: 'open' | 'accepted' | 'corrected' | 'entered' | 'unreadable'; version: number; by: string | null; at: string | null };
export type Reading = {
  job: { id: string; ref: string; kind: string; kind_label: string; state: string; mode: 'person' | 'model'; version: number; due_at: string | null; owner: string | null; owner_id: string | null; error: string | null; recheck: string | null; return_to: string | null; return_note: string | null; finish_note: string | null; created_at: string; verified_at: string | null; verified_by: string | null; project_id: string | null; renewal_id: string | null;
    receipt: { type: string; id: string | null; note: string | null; at: string } | null; made_with: { service: string; rules: string; version: number; model: string | null } };
  document: Doc & { current: boolean }; files: StoredFile[]; next: { step: string; path: string }; fields: ReadField[]; checks: Array<{ state: 'ok' | 'note' | 'differs' | 'stop'; text: string }>; has_lines: boolean; reply: string | null;
  reviews: Array<{ at: string; by: string; action: string; field: string | null; old: string | null; new: string | null; reason: string | null }>; timed: boolean;
  can: Record<'review' | 'manual' | 'retry' | 'return' | 'pass' | 'answer' | 'close' | 'recheck' | 'time', boolean>;
};

export type Claim = { kind: 'verified' | 'observation' | 'proposal' | 'missing'; text: string; type?: string; id?: string; ref?: string };
export type Answer = { id: string; ref?: string; question: string; topic?: string; as_of: string; state: string; claims: Claim[]; project?: { id: string; ref: string; name: string } | null; asked?: { item_id?: string; quantity?: number; code?: string }; options?: Array<{ field: string; id: string; label: string }> };

export type Config = { id: string; version: number; text: string; note: string; state: string; by: string | null; at: string; decided_by: string | null; current: boolean; can_decide: boolean };
export type Service = { code: string; name: string; purpose: string; checkpoint: string; manual: string; uses_model: boolean; owner: string | null; backup: string | null; owner_id: string | null; backup_id: string | null; state: string; reason: string | null; paused_by: string | null; paused_at: string | null; model_on: boolean; open: number; can_pause: boolean; can_restart: boolean; configs: Config[] };
export type Provider = { id: string; provider: string; model: string; classes: string[]; services: string[]; location: string; retention: string; reuse: string; access_roles: string; deletion: string; state: string; proposed_by: string; proposed_at: string; decided_by: string | null; decision_note: string | null; can_decide: boolean };
export type Figure = { kind: string; papers: number; fields: number | null; reviewed: number | null; correct: number | null; coverage: number | null; accuracy: number | null; timed: number; hand: number | null; assisted: number | null; saved: number | null; missed: number | null; unsupported: number | null };
export type Setup = { services: Service[]; providers: Provider[]; figures: Figure[]; target: number; can: { manage: boolean; it: boolean; config: boolean } };
export type Recovery = {
  jobs: Array<{ id: string; ref: string; service: string; subject: string | null; open: boolean; purpose: string; stage: string; state: string; error: string | null; attempts: number; next_try_at: string | null; due_at: string | null; owner: string | null; since: string }>;
  intakes: Array<{ id: string; ref: string; open: boolean; due_at: string; owner: string | null }>;
  withheld: Array<{ id: string; report_id: string; on: string; edition: number; state: string; numbers: number; reason: string | null; readers: number; open: boolean }>;
  runs: Array<{ job: string; at: string; ok: boolean; late: boolean }>; missed: Array<{ on: string; state: string }>;
};
export type Explanation = { id: string; state: string; seen: boolean; texts: { en: string; am: string } | null; made_at: string; reason: string | null; latest: number };

export const CHANNELS: Record<string, string> = { Email: 'Email', Messaging: 'Messaging app', Hand: 'By hand', Post: 'Post or courier', Scan: 'Our own scan', Download: 'Download', Other: 'Other' };
export const TOPICS: Record<string, string> = { stock: 'Stock', progress: 'Progress', position: 'Position on site', drawing: 'Current drawing', variation: 'Variation', deadline: 'Deadlines', next: 'My next work', order: 'Something is missing', search: 'Find a record' };
export const CLASSES: Record<string, string> = { TEAM: 'Ordinary project records', COST: 'Prices and costs', LIMITED: 'Personal and restricted records' };
/** Why a person fills in the details, or why a job stands still. */
export const FAULTS: Record<string, string> = {
  not_permitted: 'No language model may read this', access: 'The reader lost access', by_hand: 'Taken over by hand', waiting: 'The service did not answer in time', provider: 'The language model was switched off', version: 'The version was withdrawn', unavailable: 'The service did not answer', busy: 'The service is overloaded', timeout: 'The service took too long',
  sign_in: 'The key is not accepted', billing: 'The account has no credit', configuration: 'The model name or setting is wrong', format: 'The result had the wrong form', refused: 'The model declined the document', too_long: 'The document is too long', file: 'The file cannot be read by the service', unsupported_number: 'A number is not in the report',
};
export const WRONG: Record<string, string> = { disclosure: 'It showed something to the wrong person', decision: 'It decided something', duplicate: 'It did something twice', deadline: 'It hid a deadline', other: 'The result was wrong' };
