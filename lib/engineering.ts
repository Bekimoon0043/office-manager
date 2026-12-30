// Shapes returned by the engineering and quality reads (supabase/migrations/…001700_engineering_reads.sql) and their plain names.
import type { Approval, HistoryEvent } from '@/lib/types';
import type { Option } from '@/components/action';

export type Doc = { id: string; ref: string; title: string | null; label: string | null; revision_id: string | null; readable: boolean };
export type Blocker = { text: string; who: string | null; due?: string | null; kind?: string; id?: string };
export type Can = {
  me: string; member: boolean; manager: boolean; checker: boolean; tec: boolean;
  schedule?: boolean; record?: boolean; decide?: boolean; cancel?: boolean; retest?: boolean;
  contain?: boolean; assign?: boolean; concession?: boolean; verify?: boolean; set_verifier?: boolean; dismiss?: boolean; residual?: boolean; recur?: boolean;
};
export type Brief = { id: string; ref: string; name: string };
export type Quantities = { presented: number; accepted: number; rejected: number; held: number };

export type Impact = { id: string; cause_text: string; label: string; target_kind: string; state: string; reason: string | null; assessed_by_name: string | null; settled_at: string | null; settled_note: string | null; created_at: string };
export type Package = { id: string; code: string; name: string; state: string; measurement: string; unit: string | null; baseline_quantity: number | null; accepted_quantity: number; fraction: number | null; weight: number; progress_source: string };
export type InspectionBrief = {
  id: string; ref: string; project_id: string; check: string; quality_point_id: string; stage: string; attempt: number; state: string; result: string | null; planned_at: string; performed_at: string | null;
  reviewer: string | null; quantity: number | null; unit: string | null; accepted_quantity: number | null; held_quantity: number | null; rejected_quantity: number | null; where: string | null;
};
export type DefectBrief = {
  id: string; ref: string; title: string; project_id: string; location: string; state: string; urgent: boolean; reported_at: string; closed_at: string | null; lead: string | null; verifier: string | null;
  residual: boolean; commercial_event: boolean; holds: string | null;
};

export type Requirement = {
  id: string; ref: string; source_kind: string; clause: string | null; wording: string; location: string | null; criterion: string | null; unit: string | null; method: string | null; acceptance_by: string | null; package_id: string | null;
  state: string; missing: string | null; decision_note: string | null; created_by: string; created_by_name: string | null; decided_by_name: string | null; source: Doc | null;
};
export type DesignInput = {
  id: string; ref: string; name: string; value: string | null; unit: string | null; origin: string | null; intended_use: string | null; observed_on: string | null; is_critical: boolean; state: string; revision: number; package_id: string | null;
  owner_id: string; owner_name: string | null; engineer_name: string | null; need_by: string | null; note: string | null; source: Doc | null; used_by: Doc[];
};
export type Rfi = {
  id: string; ref: string; question: string; proposed_option: string | null; respondent: string; required_by: string; original_required_by: string; sent_on: string | null; sent_reference: string | null; state: string; response: string | null;
  disposition: string | null; disposition_note: string | null; owner_id: string; owner_name: string | null; settled_by_name: string | null; overdue: boolean; package_ids: string[]; packages: string | null; document: Doc | null; response_document: Doc | null; held: Doc[];
};
export type Life = {
  id: string; ref: string; submittal_id: string; model: string; serial: string | null; coverage: string; rating_text: string; life_low: number | null; life_high: number | null; life_unit: string; conditions: string | null; source_page: string | null;
  commissioned_on: string | null; meter_id: string | null; initial_reading: number | null; next_review_on: string | null; responsible_id: string; responsible_name: string | null; state: string; verified_by_name: string | null; created_by: string;
  missing: string | null; used: number | null; remaining_low: number | null; source: Doc | null; readings: Array<{ read_on: string; reading: number; cumulative: number; meter_id: string | null; meter_reset: boolean; note: string | null; by: string | null }>;
};
export type Activity = {
  id: string; code: string; name: string; package_id: string; package: string; owner_id: string; owner_name: string | null; quantity: number; unit: string; accepted_quantity: number; weight: number | null; duration_days: number; location: string | null;
  resources: string | null; evidence_needed: string | null; planned_start: string; planned_finish: string; forecast_start: string; forecast_finish: string; actual_start: string | null; actual_finish: string | null; state: string; blockers: Blocker[];
  links: Array<{ id: string; relation: string; lag_days: number; kind: string; code: string; name: string }>;
  entries: Array<{ id: string; work_date: string; location: string | null; quantity_reported: number; quantity_accepted: number | null; state: string; note: string | null; reported_by: string; reported_by_name: string | null; decided_by_name: string | null; decision_note: string | null; document: Doc | null }>;
  delays: Array<{ id: string; ref: string; first_impact_on: string; reason: string; prior_finish: string; forecast_finish: string; owner_name: string | null; notice_possible: boolean; recovery_action: string | null }>;
};
export type QualityPoint = {
  id: string; package_id: string; package: string; activity_id: string | null; successor_id: string | null; code: string; title: string; stage: string; kind: string; criterion: string; unit: string | null; requirement_id: string | null; reviewer_id: string;
  reviewer_name: string | null; notice_hours: number; witness_party: string | null; witness_absence_rule: string | null; needs_instrument: boolean; environment: string; sampling_plan: string | null; state: string; exclusion_reason: string | null;
  created_by: string; decided_by_name: string | null; method: Doc | null; ok: boolean; activity: string | null; successor: string | null; used: boolean;
};
export type LotRow = {
  id: string; ref: string; name: string; maker: string; workshop: string; state: string; quantity: number; unit: string; reported: number; factory: Quantities; site: Quantities; installed: number; promised_on: string | null; forecast_on: string | null;
};
export type SubmittalRow = { id: string; ref: string; title: string; manufacturer: string; model: string; state: string; replaces: string | null; to_assess: string | null };
export type FrontRow = {
  id: string; ref: string; name: string; location: string; lead: string | null; state?: string; package?: string; blockers: Blocker[]; open?: number;
  points?: { total: number; open: number; waiting: number; failed: number; accepted: number };
};
export type HandoverSection = {
  id: string; ref: string; name: string; package_ids: string[]; package_codes: string | null; required: boolean; planned_visit: string | null; state: string; blockers: Blocker[]; request_id: string | null; acceptance: string | null;
  accepted_by_client: string | null; effective_on: string | null; conditions: string | null; service_owner_name: string | null; acceptance_document: Doc | null;
  items: Array<{ id: string; kind: string; title: string; state: string; note: string | null; document: Doc | null; provided_by: string | null; provided_by_name: string | null; decided_by_name: string | null }>;
};

export type EngineeringFile = {
  project: Brief & { stage: string; is_paused: boolean; pm: string | null }; can: Can; checkers: Option[]; today: string; lookahead_until: string; packages: Package[]; counts: Record<string, number>;
  fronts?: FrontRow[]; lookahead?: Array<Pick<Activity, 'id' | 'code' | 'name' | 'state' | 'forecast_start' | 'forecast_finish' | 'planned_start' | 'planned_finish' | 'blockers'> & { owner: string | null }>;
  inspections?: InspectionBrief[]; defects?: DefectBrief[]; documents?: Array<{ document: Doc; blockers: Blocker[] }>;
  requirements?: Requirement[] | Option[]; inputs?: DesignInput[]; rfis?: Rfi[]; links?: Array<{ id: string; document: Doc; kind: string; used: string | null }>; impacts?: Impact[];
  submittals?: SubmittalRow[]; lots?: LotRow[]; life?: Life[]; activities?: Activity[]; points?: QualityPoint[];
  sections?: HandoverSection[]; blockers?: Blocker[]; obligations?: Array<{ id: string; kind: string; title: string; task_id: string; task_ref: string; task_state: string; task_readable: boolean; due_at: string | null; owner: string | null }>;
};

export type ComplianceLine = { requirement: string; offered: string; result: string; exception?: string };
export type SubmittalDetail = {
  submittal: {
    id: string; ref: string; project_id: string; package_id: string | null; requirement_id: string | null; title: string; specification: string; manufacturer: string; model: string; quantity: number | null; unit: string | null; compliance: ComplianceLine[];
    sample_ref: string | null; sample_holder: string | null; sample_result: string | null; state: string; revision: number; conditions: string | null; decision_note: string | null; created_by_name: string | null; decided_by_name: string | null; decided_at: string | null;
    data: Doc | null; package: string | null; requirement: string | null; replaces: { id: string; ref: string; manufacturer: string; model: string; compliance: ComplianceLine[] } | null; replaced_by: { id: string; ref: string; model: string; state: string } | null;
  };
  project: Brief; can: Can; impacts: Impact[]; packages: Option[]; installed: Array<{ position: string; serial: string | null; front_id: string; location: string; state: string }>; life: Life[]; review: Approval | null; history: HistoryEvent[];
};
export type LotDetail = {
  lot: {
    id: string; ref: string; project_id: string; package_id: string; submittal_id: string | null; name: string; maker: string; workshop: string; order_reference: string | null; quantity: number; unit: string; drawing_document_id: string | null; sample_ref: string | null;
    promised_on: string | null; forecast_on: string | null; responsible_id: string; responsible_name: string | null; state: string; released_at: string | null; released_by_name: string | null; created_by: string; package: string;
    submittal: { id: string; ref: string; model: string; state: string } | null; drawing: Doc | null;
  };
  project: Brief; can: Can; blockers: Blocker[]; reported: number; factory: Quantities; site: Quantities; installed: number;
  reports: Array<{ id: string; seq: number; reported_on: string; operation: string | null; basis: string; quantity: number; cumulative: number | null; increase: number | null; expected_on: string | null; note: string | null; in_question: boolean; by: string | null; document: Doc | null }>;
  checks: CheckOption[]; inspections: InspectionBrief[]; defects: DefectBrief[]; impacts: Impact[]; history: HistoryEvent[];
};
export type CheckOption = Option & { stage?: string; witness: string | null; notice_hours: number };
export type FrontDetail = {
  front: { id: string; ref: string; project_id: string; package_id: string; activity_id: string | null; name: string; location: string; lead_id: string; lead_name: string | null; crew: string | null; state: string; package: string; activity: string | null };
  project: Brief; can: Can; blockers: Blocker[]; measure: { unit: string | null; baseline: number; accepted: number; weight: number; points: number };
  documents: Array<Doc & { issue: { ref: string; label: string; issued_at: string; zone: string | null } | null }>;
  checks: Array<{ id: string; title: string; owner_id: string; owner_name: string | null; need_by: string | null; state: string; note: string | null; confirmed_at: string | null }>;
  points: Array<{
    id: string; code: string; item: string; state: string; serial: string | null; lot: string | null; installed_on: string | null; recorded_by: string | null; recorded_by_id: string | null; verified_by: string | null; document: Doc | null; needs: Blocker[];
    defect: { id: string; ref: string } | null; removed: Array<{ serial: string | null; removed_at: string; reason: string; to: string; condition: string; by: string | null }>;
  }>;
  lots: Option[]; submittals: Option[]; quality: CheckOption[]; activities: Option[]; inspections: InspectionBrief[]; history: HistoryEvent[];
};
export type InspectionDetail = {
  inspection: InspectionBrief & {
    reviewer_id: string; requested_by_name: string | null; requested_at: string; notice_evidence: string | null; personnel: string | null; environment: string | null; witness_attended: boolean | null; witness_name: string | null; instrument_ref: string | null;
    calibration_until: string | null; sample_size: number | null; sample_ids: string | null; measured: string | null; build_version: string | null; conditions: string | null; observations: string | null; departures: string | null; criterion: string;
    decision_note: string | null; decided_at: string | null; decided_by_name: string | null; performed_by_name: string | null; document: Doc | null; calibration: Doc | null; lot_id: string | null; points: Array<Option & { front_id: string; accepted: boolean }>;
  };
  check: QualityPoint & { requirement: string | null }; project: Brief; blockers: Blocker[]; checkers: Option[]; attempts: Array<InspectionBrief & { measured: string | null }>; defects: DefectBrief[]; impacts: Impact[]; history: HistoryEvent[]; can: Can;
};
export type DefectDetail = {
  defect: DefectBrief & {
    observation: string; observed_at: string; criterion: string | null; quantity: number | null; containment: string | null; extent: string | null; cause: string | null; cause_class: string | null; schedule_effect: string | null; disposition: string | null;
    concession_note: string | null; residual_note: string | null; close_note: string | null; preventive: string | null; lead_id: string; successor_id: string | null; reporter: string | null; closed_by_name: string | null; package: string | null;
    document: Doc | null; concession_document: Doc | null; residual_document: Doc | null; inspection: { id: string; ref: string; result: string } | null; lot: Brief | null; point: { code: string; front_id: string } | null; recurrence: { id: string; ref: string } | null;
  };
  project: Brief; next: { text: string; holder_names: string | null }; retest: InspectionBrief | null; checkers: Option[]; activities: Option[];
  corrections: Array<{ id: string; round: number; disposition: string; instructions: string; task_id: string; task_ref: string; task_state: string; owner: string | null; due_at: string | null; state: string; note: string | null; decided_by_name: string | null; decided_at: string | null; document: Doc | null; task_readable: boolean }>;
  review: Approval | null; history: HistoryEvent[]; can: Can;
};
export type QualityOverview = { projects: Record<string, string>; defects: DefectBrief[]; closed: DefectBrief[]; inspections: InspectionBrief[]; failed_30: number; questions_overdue: number; late_activities: number };

export const opts = (m: Record<string, string>): Option[] => Object.entries(m).map(([value, label]) => ({ value, label }));
export const SOURCE_KINDS = { agreement: 'Signed agreement', offer: 'Accepted offer', instruction: 'Client instruction', standard: 'Standard or regulation' } as Record<string, string>;
export const DISPOSITIONS = { clarified: 'It explains. Nothing changes', redesign: 'The design must change', potential_change: 'It may change scope, time or cost' } as Record<string, string>;
export const RESULTS = { complies: 'Complies', exception: 'Does not comply', unclear: 'Unclear' } as Record<string, string>;
export const WORKSHOPS = { local: 'Local workshop', overseas: 'Overseas factory' } as Record<string, string>;
export const STAGES = { factory: 'Factory', receiving: 'Receiving on site', installation: 'Installation', test: 'Test or commissioning' } as Record<string, string>;
export const CHECK_KINDS = { hold: 'Hold: later work waits for it', witness: 'Witness: a named party attends', review: 'Review of records', surveillance: 'Spot check: holds nothing' } as Record<string, string>;
export const KIND_SHORT = { hold: 'Hold point', witness: 'Witness point', review: 'Record review', surveillance: 'Spot check' } as Record<string, string>;
export const ENVIRONMENTS = { field: 'On site', workshop: 'In the workshop or factory', simulation: 'Simulation' } as Record<string, string>;
export const RELATIONS = { FS: 'After it finishes', SS: 'After it starts', FF: 'Finishes no earlier than it' } as Record<string, string>;
export const LIFE_UNITS = { hours: 'hours', cycles: 'cycles', years: 'years' } as Record<string, string>;
export const CAUSES = { internal_error: 'Our own error', supplier_defect: 'Supplier defect', client_instruction: 'Client instruction', design_clarification: 'Design clarification', changed_scope: 'Changed scope' } as Record<string, string>;
export const FIXES = { correction: 'Correct in place', rework: 'Rework', repair: 'Repair', replacement: 'Replace', rejection: 'Reject the units', concession: 'Concession' } as Record<string, string>;
export const DUTIES = { retention: 'Retention money', final_payment: 'Final payment', claim: 'Open claim', snag: 'Open snag', warranty: 'Warranty duty', service: 'Service duty', spares: 'Spare parts' } as Record<string, string>;
export const MEASURES = { tasks: 'Accepted tasks', points: 'Verified positions', activities: 'Weighted activities' } as Record<string, string>;
export const APPROVED_USES = { fabrication: 'Fabrication', installation: 'Installation', fabrication_installation: 'Fabrication and installation', as_built: 'As-built record', information: 'Information only', tender: 'Tender' } as Record<string, string>;
export const PURPOSES = { fabrication: 'Fabrication', installation: 'Installation', as_built: 'As-built record', approval: 'Approval', information: 'Information', tender: 'Tender' } as Record<string, string>;
export const HANDOVER_CLASS = { as_built: 'FILE.A58', manuals: 'FILE.A59', training: 'FILE.A60', spares: 'FILE.A61', snags: 'FILE.A62', aftercare: 'FILE.A64' } as Record<string, string>;
export const resultOf = (i: { state: string; result: string | null }) => i.result ?? i.state;
