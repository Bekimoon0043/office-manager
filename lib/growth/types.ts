import type { Option } from '@/components/action';
import type { Doc } from '@/lib/engineering';
import type { Approval, HistoryEvent } from '@/lib/types';

type S = string;
type N = number;
type Maybe = string | null;
export type Flags<K extends string> = Record<K, boolean>;
export type Capacity = { day: S; working: boolean; shift: N; down: N; booked: N; free: N; needed: N; short: N; fits: N };

// functions and units
export type GrowthHome = {
  manages: boolean; can_unit: boolean; wide: boolean;
  functions: Array<{ code: S; title: S; purpose: S; mode: S; record_id: Maybe; ref: Maybe; mine: boolean; ends_on: Maybe; owner: Maybe; review_on: Maybe }>;
  units: Array<{ id: S; ref: S; kind: S; name: S; state: S; lead: S; open_steps: N; parent: Maybe }>;
};
export type Revision = {
  id: S; no: N; kind: 'trial' | 'use'; state: S; problem: S; cases: S[]; effort: S; gain: S; evidence: S; workflows: S; stop_rule: S; products: S[]; starts_on: S; ends_on: Maybe; funding_amount: N | null; currency: Maybe; funding_ref: Maybe;
  pilot_owner_id: S; pilot_owner_name: S; alternate_id: Maybe; alternate_name: Maybe; cost_owner_id: S; cost_owner_name: S; proposed_by_name: S; decided_by_name: Maybe; decided_at: Maybe; reason: Maybe; review_on: Maybe;
  people: S[]; people_names: S[]; location_ids: S[]; places: S[];
};
export type MeasureSum = { cases: N; minutes_per_case?: N; corrections?: N; unresolved?: N };
export type Measure = { id: S; basis: 'before' | 'trial'; from_on: S; to_on: S; cases: N; handling_minutes: N; checking_minutes: N; support_minutes: N; corrections: N; unresolved: N; operating_cost: N | null; currency: Maybe; note: Maybe; recorded_by_name: S; document: Doc | null };
export type GrowthFunction = {
  code: S; title: S; purpose: S; mode: S; ref: Maybe; record_id: Maybe; state: Maybe; full: boolean; revision_id: Maybe; revisions: Revision[];
  activation: { id: S; started_at: S; started_by_name: S; stopped_at: Maybe; stopped_by_name: Maybe; stop_reason: Maybe; release: { id: S; ref: S; title: S; readable: boolean } } | null;
  restarts: Array<{ id: S; stop_reason: S; settled: S; restarted_at: S; restarted_by_name: S }>; measures: Measure[]; before: MeasureSum; trial_sum: MeasureSum; releases: Option[];
  approval: Approval | null; history: HistoryEvent[]; can: Flags<'manage' | 'propose' | 'use' | 'stop' | 'measure'>;
};
export type Step = { id: S; code: S; title: S; by_finance: boolean; owner_id: Maybe; owner_name: Maybe; due_on: Maybe; state: S; note: Maybe; done_by_name: Maybe; checked_by_name: Maybe; check_note: Maybe; document: Doc | null; can_do: boolean; can_check: boolean };
export type GrowthUnit = {
  id: S; ref: S; kind: S; name: S; state: S; parent_id: Maybe; location_id: Maybe; lead_id: S; lead_name: S; alternate_id: Maybe; alternate_name: Maybe; purpose: S; capability: Maybe; shift_starts: Maybe; shift_minutes: N | null; finance_map: Maybe; reporting: Maybe; limits: Maybe; opened_at: Maybe; opened_by_name: Maybe;
  parent: { id: S; name: S } | null; place: { id: S; name: S } | null; children: Array<{ id: S; name: S; state: S; capability: Maybe }>; steps: Step[]; downtimes: Array<{ id: S; starts_at: S; ends_at: S; reason: S; recorded_by_name: S }>; days: Capacity[] | null;
  routing: { tec: Maybe; fin: Maybe; own: boolean }; approval: Approval | null; history: HistoryEvent[]; can: Flags<'manage' | 'assign' | 'down'>;
};

// workshop
export type OrderRow = { id: S; ref: S; state: S; item: S; unit: S; variant: Maybe; revision: S; quantity: N; accepted: N; held: N; waiting: N; due_on: S; starts_on: S; planner: S; workshop: S; late: boolean; short: N; change: boolean; route: S; closed_at: Maybe };
export type Rate = { id: S; ref: S; kind: 'labor' | 'machine'; center: Maybe; amount: N; currency: S; starts_on: S; ends_on: Maybe; basis: S; state: S; proposed_by_name: S; decided_by_name: Maybe };
export type WorkshopHome = {
  orders: OrderRow[]; definitions: Array<{ id: S; ref: S; item: S; variant: Maybe; revision: S; state: S; owner: S; effective_from: S; problem: Maybe }>;
  shortages: Array<{ id: S; order_id: S; order: S; item: S; unit: S; quantity: N; pieces: N; cut_length: N | null; owner: S; needed_on: S; buy: Maybe }>;
  centers: Array<{ id: S; name: S; state: S; capability: S; today: Capacity }>; mine: Array<{ order_id: S; order: S; step: S; left: N; inspector: boolean; item: S }>;
  rates: Rate[] | null; questions: Array<{ id: S; ref: S; reason: S; item: S; lot: S; opened_at: S }>; can: Flags<'define' | 'plan' | 'rate' | 'cost'>;
};
export type WorkshopChoices = Record<'items' | 'places' | 'definitions' | 'workshops' | 'centers' | 'cost_centers' | 'engineers' | 'reviewers' | 'people' | 'projects' | 'packages' | 'documents' | 'orders' | 'buys', Option[]>;
export type Alternative = { id: S; ref: S; item: S; conversion: N; evaluation: S; restrictions: S; starts_on: S; ends_on: S; state: S };
export type Material = { id: S; line_no: N; item_id: S; item: S; item_ref: S; quantity: N; unit: S; conversion: N | null; stock_unit: S; grade: Maybe; allowance: N; cut_length: N | null; location_id: Maybe; place: Maybe; made: boolean; alternatives: Alternative[] };
export type Operation = { id: S; seq: N; after_seq: N | null; title: S; center_id: Maybe; center: Maybe; capability: Maybe; setup_minutes: N; run_minutes: N; evidence: Maybe; hold_point: boolean };
export type Checkpoint = { id: S; line_no: N; title: S; method: Maybe; unit: Maybe; rule: Maybe; low: N | null; high: N | null; sample: Maybe; reviewer_id: Maybe; reviewer_name: Maybe; failure: Maybe };
export type Definition = {
  id: S; ref: S; item_id: S; item: S; item_ref: S; unit: S; variant: Maybe; revision: S; state: S; effective_from: S; effective_until: Maybe; owner_id: S; owner_name: S; drawing_id: S; test_id: Maybe; drawing: Doc; test: Doc | null; drawing_problem: Maybe; cycle: Maybe; blocks: S[];
  materials: Material[]; operations: Operation[]; tools: Array<{ id: S; item: S }>; checks: Checkpoint[]; others: Array<{ id: S; ref: S; revision: S; variant: Maybe; state: S }>; orders: Array<{ id: S; ref: S; state: S; quantity: N }>;
  approval: Approval | null; history: HistoryEvent[]; can: Flags<'edit' | 'revise' | 'withdraw' | 'alternative'>;
};
export type Shift = { id: S; person_name: Maybe; center: Maybe; starts_at: S; ends_at: S; quantity: N };
export type WorkStep = { id: S; seq: N; title: S; hold_point: boolean; evidence: Maybe; center: Maybe; center_id: Maybe; done: N; planned: N; setup: N; run: N; last: boolean; owner_id: Maybe; owner_name: Maybe; inspector_id: Maybe; inspector_name: Maybe; passed_at: Maybe; passed_by_name: Maybe; bookings: Shift[] };
export type Inspection = { id: S; attempt: N; result: 'pass' | 'hold' | 'fail'; values: Array<{ check_id: S; value: S | N }> | null; reviewer_name: S; note: Maybe; at: S; document: Doc | null };
export type WorkUnit = { id: S; no: N; serial: Maybe; quantity: N; state: S; hold_reason: Maybe; hold_owner_name: Maybe; hold_review_on: Maybe; batch_id: Maybe; attempts: N; free: boolean; inspections: Inspection[] };
export type Need = { id: S; item: S; unit: S; net: N; gross: N; cut_length: N | null; asked: N; asked_note: Maybe; supply: Record<S, N> | null; demand: { id: S; ref: S; open: boolean } | null; shortage: { id: S; quantity: N; pieces: N; buy_request_id: Maybe; plan: Maybe } | null; alternatives: Option[] };
export type Run = { id: S; kind: 'work' | 'rework'; step: S; performed_by_name: S; started_at: S; stopped_at: S; quantity: N; machine_minutes: N; note: S; problem: Maybe; state: S; decision_note: Maybe };
export type Balance = { item_id: S; item: S; unit: S; issued: N; on_the_way: N; output: N; offcut: N; uncut: N; loss: N; waiting: N; unexplained: N };
export type Change = { id: S; ref: S; from: S; to: S; reason: S; effects: S; started: N; outstanding: N; state: S; decision: Maybe; opened_by: S; opened_by_name: S; decided_by_name: Maybe; restarted_by_name: Maybe; receipt: Maybe };
export type Outside = { id: S; ref: S; vendor: S; custodian: S; work: S; reference: S; sent_on: S; due_on: S; condition: S; unit_ids: S[]; back_ids: S[]; back_note: Maybe; state: S; missing_note: Maybe };
export type Allocation = { line_id: S; to: S; units: N; amount: N };
export type Cost = { id: S; ref: S; version: N; currency: S; material: N; labor: N; machine: N; external: N; total: N; accepted: N; each: N | null; allocation: Allocation[]; missing: S[]; state: S; reason: Maybe; prepared_by_name: S; prepared_at: S; decided_by_name: Maybe };
export type WorkOrder = Omit<OrderRow, never> & {
  origin: S; reason: S; route_reason: Maybe; vendor: Maybe; spend: N | null; currency: Maybe; spend_ref: Maybe; may_split: boolean; definition_id: S; workshop_id: S; cost_center_id: S; engineer_id: S; engineer_name: S; planner_id: S; released_by_name: Maybe; released_at: Maybe; note: Maybe; close_note: Maybe; parent_id: Maybe; charter_id: Maybe;
  location_id: S; cost_center: S; parent: { id: S; ref: S } | null; charter: { id: S; ref: S; name: S } | null; buy: Maybe;
  lines: Array<{ id: S; line_no: N; project_id: Maybe; package_id: Maybe; quantity: N; destination_id: S; needed_on: S; project: Maybe; project_ref: Maybe; package: Maybe; destination: S; sent: N }>;
  parts: Array<{ id: S; quantity: N; ended_at: Maybe; definition_id: S; revision: S; hold: Maybe; drawing: Doc }>; needs: Need[]; steps: WorkStep[]; units: WorkUnit[]; checks: Checkpoint[]; runs: Run[]; balance: Balance[]; signed: boolean;
  issues: Array<{ id: S; ref: S; item: S; unit: S; lot: S; batch_id: S; quantity: N; received: N | null; left: N; holder: S; mine: boolean }>;
  uses: Array<{ id: S; state: S; item: S; unit: S; issue: S; lines: Array<{ kind: S; quantity: N; unit_no: N | null }>; can_accept: boolean }>; changes: Change[]; outside: Outside[]; dispatches: Array<{ id: S; transfer_id: S; open: boolean; ref: S; state: S; count: N }>;
  costs: Cost[] | null; close_blocks: S[]; definitions: Option[]; approval: Approval | null; cost_approval: Approval | null; history: HistoryEvent[];
  can: Flags<'edit' | 'release' | 'lead' | 'plan' | 'review' | 'work' | 'change' | 'tec' | 'hold' | 'cost' | 'close' | 'cancel' | 'store'>;
};
export type Place = { status: S; quantity: N; place: Maybe; project: Maybe; project_id: Maybe; position: Maybe };
export type Trace = {
  found: boolean; batch_id: S; ref: S; item: S; unit: S; serial: Maybe; lot: Maybe; where: Place[];
  made: { order_id: S; order: S; no: N; revision: S; accepted_at: Maybe; materials: Array<{ item: S; unit: S; quantity: N; lot: S; issue: S }>; work: Array<{ step: S; by: S; at: S; kind: S }>; inspections: Array<{ attempt: N; result: S; by: S; at: S }> } | null;
  reaches: Array<{ unit_id: S; serial: Maybe; no: N; order_id: S; order: S; state: S; quantity: N; where: Place[] }>;
  question: { id: S; ref: S; reason: S; opened_by_name: S; opened_at: S; closed_at: Maybe; outcome: Maybe; document?: Doc | null; impacts: Array<{ id: S; project: Maybe; order?: Maybe; owner_name: S; unit_ids: S[]; outcome: Maybe; settled_at: Maybe; mine: boolean }> } | null;
  questions: Array<{ id: S; ref: S; reason: S; closed_at: Maybe }>; can_question: boolean; can_close: boolean;
};

// software and customers
export type Figures = Record<'planned' | 'succeeded' | 'failed' | 'pending' | 'attempted' | 'blocking', N>;
export type ReleaseBrief = { id: S; ref: S; state: S; version: S; product?: S; window_from: S; figures: Figures };
export type IncidentBrief = { id: S; ref: S; title: S; state: S; major: boolean; product?: S; version: S; owner?: S; started_at: S };
export type ProductsHome = {
  products: Array<{ id: S; ref: S; name: S; stage: S; lead_name: S; build: Maybe; incidents: N; major: N; releases: N }>; releases: ReleaseBrief[]; incidents: IncidentBrief[];
  customers: Array<{ id: S; ref: S; name: S; state: S; owner: S; ends_on: Maybe; open: N }>; people: Option[]; documents: Option[]; can: Flags<'product' | 'customer'>;
};
export type WorkItem = {
  id: S; ref: S; kind: 'initiative' | 'item'; parent: Maybe; parent_id: Maybe; title: S; problem: S; outcome: S; scope: Maybe; priority: S; demand: Maybe; effort: Maybe; charter_id: Maybe; agreement_ref: Maybe; budget_owner_id: Maybe; budget_owner_name: Maybe; starts_on: Maybe; target_on: Maybe; acceptance: Maybe;
  depends_on_id: Maybe; developer_id: Maybe; developer_name: Maybe; reviewer_id: Maybe; reviewer_name: Maybe; build_id: Maybe; build: Maybe; waits_for: Maybe; state: S; note: Maybe; mine: boolean;
};
export type Build = { id: S; ref: S; version: S; source_revision: S; artifact: S; artifact_no: N; environment: S; components: S; tests: S; limitations: S; untested: Maybe; rollback_id: Maybe; rollback: Maybe; rollback_note: Maybe; created_by_name: S; created_at: S; changes: N };
export type Plan = { id: S; ref: S; name: S; revision: N; edition: Maybe; basis: S; price: N; currency: S; grace_days: N; upgrade: S; cancellation: S; support: S; last_seat: S; effective_from: S; state: S; request_id: Maybe };
export type Product = {
  id: S; ref: S; name: S; purpose: S; stage: S; lead_id: S; lead_name: S; support_id: S; support_name: S; alternate_id: Maybe; alternate_name: Maybe; data_classes: S; environments: S; components: S[];
  names: Array<{ id: S; name: S; until_at: S; changed_by_name: S }>; stages: Array<{ id: S; from_stage: S; to_stage: S; reason: S; decided_on: S; decided_by_name: S; recorded_at: S }>; work: WorkItem[]; builds: Build[]; releases: ReleaseBrief[]; plans: Plan[]; incidents: IncidentBrief[]; customers: N;
  people: Option[]; developers: Option[]; operators: Option[]; reviewers: Option[]; documents: Option[]; charters: Option[]; target_customers: Option[]; history: HistoryEvent[]; can: Flags<'lead' | 'manage' | 'build' | 'work' | 'plan' | 'incident' | 'use'>;
};
export type Target = {
  id: S; group_no: N; name: S; customer_id: Maybe; attempts: Array<{ id: S; attempt: N; outcome: S; version: Maybe; report: S; blocks_reopening: boolean; at: S; by_name: S }>;
  recoveries: Array<{ id: S; version: S; files_kept: boolean; reopened: boolean; opened_file: S; confirmed_by: S; note: S; at: S; by_name: S }>;
};
export type ProductRelease = {
  id: S; ref: S; product_id: S; product: S; build_id: S; revision: N; state: S; artifact: S; artifact_same: boolean; audience: S; changes: S; test_data: S; window_from: S; window_to: S; observe_until: S; operator_id: S; operator_name: S; reviewer_id: S; reviewer_name: S; checks: Record<S, S> | null; checked_at: Maybe; note: Maybe; created_by_name: S; open_group: N; document: Doc | null;
  build: Omit<Build, 'rollback'> & { rollback: { id: S; version: S } | null }; figures: Figures; points: S[]; targets: Target[]; groups: Array<{ id: S; decision: S; reason: S; at: S; by_name: S; group_no: N | null }>; builds: Option[]; incidents: Array<{ id: S; ref: S; title: S; state: S }>; documents: Option[];
  approval: Approval | null; history: HistoryEvent[]; can: Flags<'edit' | 'verify' | 'deploy' | 'recover' | 'group'>;
};
export type Message = { id: S; body: S; at: S; by_name: S };
export type Report = { id: S; incident_id: S; customer_id: S; customer?: S; incident?: S; incident_state?: S; reporter: S; channel: S; summary: S; owner_id: S; owner_name: S; next_response_at: S; recovered_note: Maybe; state: S; messages: Message[] };
export type Incident = {
  id: S; ref: S; title: S; state: S; major: boolean; product_id: S; product: S; version: S; impact: S; workaround: S; correction: Maybe; started_at: S; owner_id: S; owner_name: S; closed_at: Maybe; closed_by_name: Maybe; release: { id: S; ref: S } | null; affected: N; waiting: N; reports: Report[]; customers: Option[];
  history: HistoryEvent[]; can: Flags<'fix' | 'reopen' | 'close'>;
};
export type Entitlement = {
  id: S; ref: S; plan: S; plan_revision: N; product: S; product_id: S; seats: N; used: N; starts_on: S; ends_on: S; over: boolean; grace_until: S; state: S; request_id: Maybe;
  seats_list: Array<{ id: S; holder: S; state: S; requested_at: S; end_reason: Maybe }>; renewal: { id: S; ends_on: S; owner_name: S; proposal: Maybe; outcome: Maybe; new_end: Maybe; note: Maybe } | null;
};
export type Bill = { id: S; invoice_ref: S; period: S; quantity: N; currency: S; amount: N; adjustment: N; adjustment_note: Maybe; due_on: S; due_basis: S; checked_at: Maybe; checked_by_name: Maybe; recorded_by_name: S; received: N; receipts: Array<{ id: S; amount: N; received_on: S; reference: S }>; can_check: boolean; can_receive: boolean };
export type Customer = {
  id: S; ref: S; name: S; state: S; agreement_ref: S; document_id: Maybe; document: Doc | null; contacts: Array<{ name: S; role: S; route: S }>; owner_id: S; owner_name: S; assigned: S[]; assigned_names: S[]; starts_on: S; ends_on: Maybe; exit_on: Maybe; exit_note: Maybe; verified_note: Maybe; verified_by_name: Maybe; verified_at: Maybe;
  entitlements: Entitlement[]; bills: Bill[]; reports: Report[]; plans: Option[]; people: Option[]; documents: Option[]; exit_blocks: S[]; history: HistoryEvent[]; can: Flags<'edit' | 'verify' | 'work' | 'bill' | 'leave' | 'close'>;
};

// events and bidding
export type Totals = Record<'capacity' | 'confirmed' | 'held' | 'cancelled' | 'expired' | 'entered' | 'refused' | 'exceptions', N>;
export type EventsHome = {
  events: Array<{ id: S; ref: S; title: S; place: S; time_zone: S; state: S; organizer: S; starts_at: Maybe; totals: Totals; runs: boolean }>;
  organizers: Array<{ id: S; ref: S; name: S; contact: S; state: S; support_id: S; support_name: S; operators: S[]; operator_names: S[]; runs: boolean; can_verify: boolean; verified_by_name: Maybe }>; people: Option[]; can: Flags<'organizer' | 'event'>;
};
export type Session = { id: S; name: S; starts_at: S; ends_at: S; capacity: N; used: N; left: N; entered: N; cancelled_at: Maybe };
export type Booking = { id: S; ref: S; session: S; session_id: S; participant: S; contact: S; places: N; state: S; hold_until: Maybe; payment_ref: Maybe; paid_amount: N | null; places_list: Array<{ ref: S; first_at: Maybe }> };
export type EventPage = {
  id: S; ref: S; title: S; state: S; place: S; time_zone: S; opens_at: S; closes_at: S; criteria: S; cancellation: S; reentry: S; hold_minutes: N; paid: boolean; price: N | null; currency: Maybe; report: Record<S, unknown> | null; revision: N; organizer_id: S; organizer: S; support: S; totals: Totals; runs: boolean; sessions: Session[]; bookings: Booking[] | null;
  exceptions: Array<{ id: S; ref: S; kind: S; session: S; capacity: N; confirmed: N; holds: N; requested: N; proposal: S; resolution: Maybe; state: S; owner_name: S; decided_by_name: Maybe; mine: boolean }>; revisions: Array<{ id: S; no: N; reason: Maybe; published_at: S; published_by_name: S }>;
  approval: Approval | null; history: HistoryEvent[]; can: Flags<'edit' | 'publish' | 'book' | 'enter' | 'finish' | 'cancel'>;
};
export type BidRule = { id: S; ref: S; name: S; revision: N; direction: S; tie_rule: S; second_rule: S; withdrawal: S; extend_minutes: N; fees: S; disputes: S; state: S; request_id?: Maybe };
export type BiddingHome = {
  listings: Array<{ id: S; ref: S; title: S; state: S; direction: S; currency: S; opens_at: S; closes_at: S; offers: N; reviewer: S; mine: boolean }>;
  accounts: Array<{ id: S; ref: S; name: S; contact: S; is_company: boolean; people: S[]; state: S; verified_note: Maybe; verified_by_name: Maybe; can_check: boolean }>; rules: BidRule[]; people: Option[]; reviewers: Option[]; documents: Option[]; can: boolean;
};
export type Listing = {
  id: S; ref: S; title: S; state: S; seller_id: S; seller: S; rule_id: S; rule: BidRule; description: S; ownership: S; document_id: Maybe; document: Doc | null; location: S; quantity: N; unit: S; condition: S; uncertain: S; inspection: S; currency: S; limit_amount: N | null; step: N | null; eligibility: S; opens_at: S; closes_at: S; revision: N; reviewer_id: S; reviewer_name: S; note: Maybe;
  involved: boolean; visible: boolean; over: boolean; bids: Array<{ id: S; ref: S; account: Maybe; amount: N | null; received_at: S; state: S; reason: Maybe }>;
  results: Array<{ id: S; round: N; cutoff: S; basis: S; needs_review: boolean; state: S; note: Maybe; bid_id: Maybe; winner: { ref: S; account: S; amount: N; received_at: S } | null }>;
  disputes: Array<{ id: S; ref: S; stage: S; details: S; raised_by_name: S; raised_at: S; outcome: Maybe; settled_at: Maybe; settled_by_name: Maybe; mine: boolean }>;
  fulfilment: { id: S; ref: S; agreed: S; state: S; collected_on: Maybe; delivered_on: Maybe; inspected_on: Maybe; inspection: Maybe; paid_on: Maybe; payment_ref: Maybe; disposal_ref: Maybe; buy_request_id: Maybe; buy: Maybe } | null;
  accounts: Option[]; buys: Option[]; history: HistoryEvent[]; can: Flags<'edit' | 'publish' | 'offer' | 'close' | 'cancel' | 'award' | 'disqualify' | 'fulfil' | 'dispute'>;
};

// units and spaces
export type EstateHome = {
  units: Array<{ id: S; ref: S; building: S; floor: S; code: S; label: Maybe; kind: S; area: N | null; build_state: S; sale_state: S; project: S; until: Maybe }>;
  late: Array<{ unit_id: S; unit: S; title: S; amount: N; currency: S; due_on: S; state: S }>; projects: Option[]; documents: Option[]; can: boolean;
};
export type Payment = { id: S; title: S; due_event: S; due_on: S; amount: N; currency: S; receipt_ref: Maybe; received_on: Maybe; received: N | null; verified_by_name: Maybe; state: S; review_note: Maybe };
export type Hold = { id: S; ref: S; purchaser: S; contact: Maybe; terms: S; starts_at: S; ends_at: Maybe; state: S; agreement_ref: Maybe; end_reason: Maybe; requested_by_name: S; decided_by_name: Maybe; document: Doc | null; request_id: Maybe; payments: Payment[] | null };
export type EstateUnit = {
  id: S; ref: S; building: S; floor: S; code: S; label: Maybe; kind: S; area: N | null; area_basis: S; shared_with: Maybe; drawing_id: S; build_state: S; sale_state: S; project: { id: S; ref: S; name: S; open: boolean }; drawing: Doc;
  tracks: Array<{ id: N; track: S; from_state: Maybe; to_state: S; reason: S; at: S; by_name: S; document: Doc | null }>; holds: Hold[];
  changes: Array<{ id: S; ref: S; request: S; services: S; packages: S[]; package_ids: S[]; before: Maybe; after: Maybe; cost: N | null; currency: Maybe; days: N | null; review_note: Maybe; state: S; requested_by_name: S; requested_at: S; decision_note: Maybe; request_id: Maybe }>;
  handover: { inspected_on: S; defects: S; keys: S; equipment: S; manuals: S; aftercare_name: S; received_by: S; handed_on: S; document: Doc } | null; packages: Option[]; managers: Option[]; documents: Option[]; history: HistoryEvent[];
  can: Flags<'edit' | 'build' | 'inspect' | 'manage' | 'hold' | 'pay' | 'settle_late' | 'change' | 'price' | 'issue' | 'handover'>;
};
export type SpacesHome = { zones: Array<{ id: S; ref: S; name: S; project: S; credited_at: Maybe; open: N; places: N }>; projects: Option[]; packages: Option[]; can: boolean };
export type Interface = { id: S; ref: S; title: S; required: S; from: S; to: S; giver_name: S; receiver_name: S; due_on: S; state: S; answer: Maybe; document: Doc | null; can_give: boolean; can_take: boolean; late: boolean };
export type SpaceCheck = { id: S; title: S; basis: S[]; reviewer_id: S; reviewer_name: S; state: S; rationale: Maybe; note: Maybe; document: Doc | null; at: Maybe; mine: boolean };
export type SpaceConfig = { id: S; ref: S; no: N; place: S; equipment_ref: S; batch_id: Maybe; drawing_id: S; drawing: Doc; software_ref: S; build_id: Maybe; setting_ref: S; rollback_ref: S; owner_id: S; owner_name: S; reason: S; changed: S[] | null; replaces: Maybe; state: S; from_at: S; until_at: Maybe; checks: SpaceCheck[] };
export type Space = {
  id: S; ref: S; name: S; project_id: S; project: { id: S; ref: S; name: S }; milestone: S; weight: N | null; credited_at: Maybe; credited_by_name: Maybe; credit_note: Maybe; credit_document: Doc | null; blocks: S[]; at: Maybe; interfaces: Interface[]; configs: SpaceConfig[];
  packages: Option[]; people: Option[]; reviewers: Option[]; builds: Option[]; documents: Option[]; history: HistoryEvent[]; can: Flags<'manage' | 'config' | 'accept'>;
};
