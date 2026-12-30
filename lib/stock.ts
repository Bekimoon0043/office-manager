// Shapes returned by the stock reads (supabase/migrations/…002100_stock_reads.sql) and the words of this module.
import type { Option } from '@/components/action';
import type { Doc } from '@/lib/engineering';
import type { Approval, HistoryEvent } from '@/lib/types';

export type Me = { id: string; store: boolean; engineer: boolean; reviewer: boolean; accounts: boolean; management: boolean; finance: boolean; staff: boolean; keeps: string[] };
type Named = { id: string; ref: string; name: string };
type Rights = Record<string, boolean>;

export type Totals = { accepted: number; on_hold: number; issued: number; on_the_way: number; repair: number; installed: number; reserved: number; free: number; incoming: number };
export type Reorder = { free: number; incoming: number; reorder_at: number; target: number | null; pack_size: number | null; lead_days: number | null; low: boolean; suggest: number | null };
export type Unit = { id: string; ref: string; item_id: string; item_ref: string; item: string; model: string | null; unit: string; tracking: string; serial: string | null; lot_no: string | null; expires_on: string | null; calibrated_until: string | null; owner_kind: string; condition: string | null; bin: string | null; held_by: string | null };
export type UnitPlace = { open: boolean; status: string; quantity: number; location_id: string | null; place: string | null; place_ref: string | null; keeper: string | null; holder: string | null; issue_id: string | null; transfer_id: string | null; service_id: string | null; link_ref: string | null; vendor: string | null; due_on: string | null; project: string | null; installed_at: string | null };
export type Issue = { id: string; ref: string; item: string; unit: string; batch_id: string; batch_ref: string; serial: string | null; quantity: number; purpose: string; holder_id: string; holder: string | null; issued_at: string; place: string; project: string | null; due_on: string | null; extended_to: string | null; on_the_way: number; with_holder: number; left: number; overdue: boolean; state: string; waiting?: string; waiting_quantity?: number };
export type Transfer = { id: string; ref: string; from: string; to: string; reason: string; state: string; expected_on: string; sent_at: string | null; late: boolean; on_the_way: number; goods: string | null };
export type SupplyTotals = { ordered: number; arrived: number; returned: number; accepted: number; waiting: number; held: number; rejected: number; undelivered: number; still_needed: number };
export type Supply = { id: string; ref: string; item_id: string; item: string; unit: string; supplier: string; order_reference: string; state: string; expected_on: string | null; place: string; project: string | null; buyer: string | null; totals: SupplyTotals; late: boolean };
export type Demand = { id: string; ref: string; item_id: string; item: string; unit: string; quantity: number; covered: number; uncovered: number; one_piece: boolean; needed_on: string; state: string; use: string; late: boolean; project: string | null; package: string | null; requested_by: string | null };
export type Case = { id: string; ref: string; kind: string; title: string; state: string; owner: string | null; check_on: string; late: boolean; opened_at: string; quantity: number | null; place: string | null; readable?: boolean };
export type Service = { readable?: boolean; id: string; ref: string; kind: string; symptom: string; state: string; review: string | null; due_on: string | null; expected_on: string | null; vendor: string | null; late: boolean; item: string; batch_id: string; batch_ref: string; serial: string | null; owner: string | null; place: string | null; closed_at: string | null; test_result: string | null };
export type Change = { kind: 'adjustment' | 'disposal'; id: string; ref: string; item: string; unit: string; quantity: number; state: string; place: string; created_at: string; why: string };
export type Count = { id: string; ref: string; kind: string; name: string; state: string; cutoff_at: string; due_on: string; late: boolean; owner: string | null; reviewer: string | null; zones: { total: number; done: number; inaccessible: number }; unresolved: number };
export type Move = { id: number; quantity: number; action: string; from_status: string; to_status: string; from_place: string | null; to_place: string | null; from_holder: string | null; to_holder: string | null; occurred_at: string; posted_at: string; late: boolean; actor: string | null; note: string | null; batch_id: string; batch_ref: string; serial: string | null; item: string; unit: string };

export type Overview = {
  me: Me; today: string;
  receive?: Issue[]; arrivals?: Transfer[]; inspect?: Array<Unit & { location_id: string; place: string; status: string; quantity: number }>; expected?: Supply[]; demands?: Demand[]; overdue?: Issue[]; cases?: Case[]; confirm?: Issue[];
  low?: Array<{ id: string; ref: string; name: string; unit: string } & Reorder>; going_back?: Array<Unit & { owner_name: string | null; owner_due_on: string; late: boolean }>; integrity?: Array<{ id: string; summary: string }>;
  items?: Array<{ id: string; ref: string; name: string; category: string; model: string | null; manufacturer: string | null; unit: string; state: string; aliases: string[]; totals: Totals; places: string | null }>;
  places?: Array<{ id: string; ref: string; name: string; kind: string; is_active: boolean; custodian: string | null; backup: string | null; project: string | null; kinds_held: number; uncovered: boolean }>;
  held?: Issue[]; past?: Issue[]; supplies?: Supply[]; transfers?: Transfer[]; issues?: Issue[]; counts?: Count[]; changes?: Change[]; accuracy?: { comparable: number; matching: number };
  services?: Service[]; schedules?: Array<{ id: string; kind: string; title: string; next_on: string | null; next_reading: number | null; reading_unit: string | null; owner: string | null; batch_id: string; batch_ref: string; item: string; late: boolean }>;
  units?: Array<Unit & { value_status: string; amount: number | null; currency: string | null; quantity: number }>; totals?: Array<{ status: string; currency: string | null; amount: number | null; units: number }>;
};

export type ItemDetail = {
  me: Me; similar: Array<{ id: string; ref: string; name: string }>; totals: Totals; reorder: Reorder | null; review: Approval | null; history: HistoryEvent[]; can: Rights;
  item: Named & { category: string; tracking: string; unit: string; whole_units: boolean; order_unit: string | null; order_ratio: number | null; pack_size: number | null; manufacturer: string | null; model: string | null; grade: string | null; specification: string | null; aliases: string[]; technical: boolean; needs_expiry: boolean; needs_calibration: boolean; needs_certificate: boolean; parts: string[]; reorder_at: number | null; target: number | null; lead_days: number | null; alternative_of_id: string | null; state: string; decision_note: string | null; retired_reason: string | null; created_by_name: string | null; document: Doc | null; alternative_of: Named | null; replaced_by: Named | null };
  places: Array<{ id: string; name: string; project: string | null; custodian: string | null; accepted: number; reserved: number; on_hold: number; free: number }>;
  units: Array<Unit & { places: UnitPlace[] }>; reservations: Array<{ quantity: number; place: string; demand_id: string | null; for: string | null; needed_on: string }>;
  incoming: Array<{ id: string | null; ref: string; undelivered: number; expected_on: string | null; place: string; allocated: boolean }>;
};
export type UnitDetail = {
  me: Me; full: boolean; places: UnitPlace[]; gone: boolean; last_seen: string | null; services: Service[]; cases: Case[]; moves: Move[]; documents: Doc[]; history: HistoryEvent[];
  unit: Unit & { manufacturer: string | null; category: string; specification: string | null; parts: string[]; no_serial_reason: string | null; commissioned_on: string | null; origin: string; needs_calibration: boolean; technical: boolean; created_at: string; owner_name: string | null; owner_due_on: string | null; for_project: string | null; title_document: Doc | null; parent: { id: string; ref: string } | null; pieces: Array<{ id: string; ref: string; quantity: number | null }>;
    receipt: { ref: string; arrived_at: string; supply_id: string; supply_ref: string; supplier: string; order_reference: string; readable: boolean; document: Doc | null } | null };
  schedules: Array<{ id: string; kind: string; title: string; next_on: string | null; next_reading: number | null; reading_unit: string | null; every_days: number | null; every_reading: number | null; is_active: boolean; owner_name: string | null; source: Doc | null; source_page: string | null }>;
  readings: Array<{ read_on: string; reading: number; total: number; unit: string; is_reset: boolean; reason: string | null; by: string | null }>;
  values: Array<{ version: number; status: string; amount: number | null; currency: string | null; basis: string | null; valued_on: string | null; account_ref: string | null; recorded_at: string; recorded_by_name: string | null; document: Doc | null }> | null;
  label: { printed_at: string; token: string | null } | null; disposal: Change | null;
  can: Rights & { issue_id: never } & Record<string, boolean>;
};
export type PlaceDetail = {
  me: Me; full: boolean; can: Rights; moves: Move[]; history: HistoryEvent[];
  place: Named & { kind: string; address: string | null; is_active: boolean; custodian_id: string; backup_id: string | null; project_id: string | null; custodian: string | null; backup: string | null; project: string | null; covered: boolean };
  goods: Array<Unit & { status: string; quantity: number }>; free: Array<{ id: string; name: string; unit: string; free: number; reserved: number }>;
  reservations: Array<{ id: string; demand_id: string; ref: string; item: string; unit: string; quantity: number; needed_on: string; project: string; readable: boolean }>;
};
export type SupplyDetail = {
  /** set when the delivery belongs to a purchase order */
  order?: { id: string; po_no: string; readable: boolean };
  me: Me; can: Rights; history: HistoryEvent[];
  supply: Supply & { buyer_id: string; quantity: number; location_id: string; project_id: string | null; package_id: string | null; submittal_id: string | null; tracking: string; item_ref: string; technical: boolean; needs_expiry: boolean; needs_certificate: boolean; order_unit: string | null; order_ratio: number | null; submittal: string | null; package: string | null; close_reason: string | null };
  receipts: Array<{ id: string; ref: string; quantity: number; arrived_at: string; damage: string | null; replacement: boolean; received_by_name: string | null; place: string; document: Doc | null }>; units: Array<Unit & { places: UnitPlace[] }>;
};
export type DemandDetail = {
  /** set when the request came from purchasing */
  need?: { request_id: string; ref: string; readable: boolean };
  me: Me; can: Rights; history: HistoryEvent[]; demand: Demand & { project_id: string; project_open: boolean; package_id: string | null; destination_id: string | null; destination: string | null; tracking: string };
  reservations: Array<{ id: string; quantity: number; open_quantity: number; used_quantity: number; location_id: string; batch_id: string | null; place: string; batch: string | null; confirmed_by_name: string | null; confirmed_at: string; can_issue: boolean; can_release: boolean }>;
  available: Array<{ location_id: string; place: string; custodian: string | null; free: number; other_project: boolean; mine: boolean; batches: Array<Option & { free: number }> }>;
  incoming: Array<{ ref: string; undelivered: number; expected_on: string | null; in_time: boolean | null; mine: boolean }>;
};
export type IssueDetail = {
  me: Me; can: Rights; history: HistoryEvent[]; cases: Case[]; return_to: Option[];
  issue: Issue & { project_id: string | null; project_open: boolean; location_id: string; condition: string | null; note: string | null; accurate_work: boolean; issued_by_name: string | null; parts: string[]; tracking: string; package: string | null; document: Doc | null; demand: { id: string; ref: string } | null; service: { id: string; ref: string } | null };
  closings: Array<{ id: string; kind: string; quantity: number; activity: string | null; note: string | null; happened_on: string | null; state: string; reported_at: string; reported_by_name: string | null; decided_by_name: string | null; decided_at: string | null; decision_note: string | null; good_quantity: number | null; poor_quantity: number | null; missing_parts: string[] | null; place: string | null; document: Doc | null; can_decide: boolean }>;
  fitted: Array<{ front_id: string; where: string; counted: boolean; readable: boolean }>;
};
export type TransferDetail = {
  me: Me; can: Rights; history: HistoryEvent[]; review: Approval | null; cases: Case[];
  transfer: Transfer & { contact: string | null; dispatch_note: string | null; requested_by_name: string | null; sent_by_name: string | null; document: Doc | null; from_keeper: string | null; to_keeper: string | null; from_location_id: string; to_location_id: string; close_reason: string | null };
  lines: Array<Unit & { quantity: number; good: number; damaged: number; returned: number; written_off: number; on_the_way: number; batch_id: string }>;
};
export type ServiceDetail = {
  me: Me; can: Rights; history: HistoryEvent[]; places: UnitPlace[]; warranties: Array<{ title: string; next_on: string | null }>; parts: Array<Issue & { readable: boolean }>;
  service: Service & { location_id: string; warranty: string | null; review_note: string | null; work_done: string | null; fee_reference: string | null; requested_by_name: string | null; reviewed_by_name: string | null; verified_by_name: string | null; handled_by_name: string | null; created_at: string };
};
export type CaseDetail = {
  me: Me; can: Rights; history: HistoryEvent[]; unit: Unit | null; places: UnitPlace[]; link: { type: string; id: string; ref: string } | null; goods: Option[]; changes: Change[];
  case: Case & { details: string | null; owner_id: string; opened_by_name: string | null; closed_by_name: string | null; closed_at: string | null; resolution: string | null; location_id: string | null };
};
export type CountLine = {
  id: string; ref: string; zone_id: string; batch_id: string | null; item_id: string | null; item: string | null; unit: string | null; tracking: string | null; description: string; serial: string | null; no_serial_reason: string | null; quantity: number; observed_at: string; owner_kind: string; owner_name: string | null; condition: string; bin: string | null; note: string | null; recount: number | null; recount_note: string | null; conflict: string | null; state: string; exclude_reason: string | null; review_on: string | null;
  batch_ref: string | null; place: string; zone: string; counted_by_name: string | null; recount_by_name: string | null; holder: string | null; follow_up: string | null; document: Doc | null; at_cutoff: number | null; movements: Array<{ direction: string; quantity: number; moved_at: string; holder: string | null; note: string }>; difference: number | null; expected: number | null; can_adjust: boolean; buckets: string[]; adjustment: Change | null; lot_no: string | null;
};
export type CountDetail = {
  me: Me; can: Rights; history: HistoryEvent[]; review: Approval | null; blind: boolean; count: Count & { close_note: string | null };
  zones: Array<{ id: string; name: string; state: string; note: string | null; place: string; location_id: string; counter: string | null; mine: boolean; lines: number }>; lines: CountLine[]; not_counted: Array<Unit & { place: string }>;
};
export type ChangeDetail = {
  me: Me; can: Rights; history: HistoryEvent[]; review: Approval | null; unit: Unit | null;
  change: Change & { bucket: string; created_by_name: string | null; document: Doc | null; cause?: string; corrective?: string; system_quantity?: number; counted_quantity?: number; count?: { id: string; ref: string; line: string; first: number; second: number | null } | null; case?: { id: string; ref: string; title: string } | null; method?: string; reason?: string; condition?: string; recipient?: string | null; released_on?: string | null; released_by_name?: string | null; proceeds_ref?: string | null; proof?: Doc | null; recovered?: Unit[] };
};
export type ReconcileRow = { item: string; item_id: string; ref: string; unit: string; owner_kind: string; opening: number; received: number; moved_in: number; found: number; used: number; moved_out: number; handed_over: number; written_off: number; installed: number; issued: number; in_store: number; in_repair: number; balanced: boolean };
export type ProjectStock = {
  me: Me; project: { id: string; ref: string | null; name: string; stage: string; is_paused: boolean }; today: string; demands: Demand[]; places: Array<{ id: string; name: string; custodian: string | null; is_active: boolean }>; supplies: Supply[]; issues: Issue[]; transfers: Transfer[]; reconcile: ReconcileRow[]; blockers: Array<{ text: string; type: string; id: string }>; moves: Move[]; can: Rights;
};
export type StockReport = {
  moves: Array<{ item: string; unit: string; what: string; quantity: number; late: number }>; waiting: Array<{ item: string; unit: string; status: string; quantity: number }>; owed: Array<{ ref: string; item: string; unit: string; supplier: string; quantity: number }>; cases: Case[]; needs: Demand[]; overdue: Issue[]; counts?: Count[]; services?: Service[]; unvalued?: number;
};

type Words = Record<string, string>;
export const CATEGORIES: Words = { equipment: 'Equipment', component: 'Component', bulk: 'Bulk material', reel: 'Cable or pipe', consumable: 'Consumable', tool: 'Tool', installed: 'Installed asset' };
export const TRACKING: Words = { quantity: 'By quantity', lot: 'By lot', reel: 'By reel or length', serial: 'Each unit by serial number' };
export const PLACE_KINDS: Words = { store: 'Store', office: 'Office', workshop: 'Workshop', site: 'Project site', vendor: 'At a vendor' };
export const OWNERS: Words = { company: 'The company', client: 'The client', lessor: 'A hire company', supplier: 'The supplier', unknown: 'Not known' };
export const PURPOSES: Words = { installation: 'To install', consumption: 'To use up', loan: 'On loan, to return', spares: 'Spare part for a repair' };
export const SERVICE_KINDS: Words = { repair: 'Repair', service: 'Service', calibration: 'Calibration' };
export const CASE_KINDS: Words = { missing: 'Missing', damage: 'Damaged', missing_part: 'A part is missing', loss: 'Reported lost', wrong_place: 'Seen in another place', conflict: 'Counted twice' };
export const REPORT_KINDS: Words = { damage: 'It is damaged', missing_part: 'A part is missing', loss: 'It is lost', wrong_place: 'It is in another place' };
export const COUNT_KINDS: Words = { opening: 'Opening count', cycle: 'Stocktake' };
export const CONDITIONS: Words = { serviceable: 'Works', restricted: 'Works with limits', damaged: 'Damaged', unknown: 'Not known', unconfirmed: 'Not confirmed' };
export const SCHEDULE_KINDS: Words = { service: 'Service', calibration: 'Calibration', warranty: 'Warranty end', client: 'Agreed with the client', life: 'Expected life' };
export const METHODS: Words = { sale: 'Sale', scrap: 'Scrap', donation: 'Donation', destruction: 'Destruction' };
export const VALUE_STATES: Words = { verified: 'Verified cost', provisional: 'Estimate', pending: 'Not known yet', outside: 'Belongs to others' };
export const CLOSING_KINDS: Words = { use: 'Used', waste: 'Waste', return: 'Return', client: 'Handed to the client' };
export const BUCKETS: Words = { inspection: 'To inspect', accepted: 'Accepted', quarantine: 'On hold', rejected: 'Rejected', issued: 'With a person', transit: 'On the way', repair: 'Away for repair', installed: 'Installed' };
/** Where a movement comes from or goes to when it is outside our places. */
export const OUTSIDE: Words = { supplier: 'supplier', opening: 'opening count', used: 'used', waste: 'waste', client: 'client', owner: 'its owner', lost: 'written off', disposed: 'disposed of', split: 'another piece', found: 'found' };

export const unitName = (u: { item: string; serial?: string | null; lot_no?: string | null }) => [u.item, u.serial ?? u.lot_no].filter(Boolean).join(' ');
export const choose = (m: Words): Option[] => Object.entries(m).map(([value, label]) => ({ value, label }));
