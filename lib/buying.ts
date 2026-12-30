// Shapes returned by the purchasing reads (supabase/migrations/…002500_buying_reads.sql) and the words of this module.
import type { Doc } from '@/lib/engineering';
import type { SupplyTotals } from '@/lib/stock';
import type { Approval, HistoryEvent } from '@/lib/types';

export type BuyMe = { id: string; accounts: boolean; finance: boolean; buyer: boolean; engineer: boolean; reviewer: boolean; store: boolean; management: boolean; money: boolean; suppliers: boolean; owner: boolean };
type Rights = Record<string, boolean>;
export type Figures = { needed: number; from_stock: number; inbound: number; ordered: number; late: number; late_undecided: number; gap: number; gap_in_time: number };

export type Need = { id: string; ref: string; request_id: string; request_ref: string; description: string; quantity: number; unit: string; needed_on: string; kind: string; technical: boolean; priority: string; project_id: string | null; project: string | null; requester: string | null; figures: Figures; has_budget: boolean; round_id: string | null; late: boolean; state: string };
export type Round = { id: string; ref: string; title: string; state: string; project_id?: string | null; project: string | null; respond_by: string; accountant: string | null; needed: number; late: boolean; offers: number; fewest: number | null; missing: number; to_check: number };
export type Order = { id: string; ref: string; po_no: string | null; supplier: string; state: string; project: string | null; project_id: string | null; buyer: string | null; buyer_id: string; promised_on: string; expected_on: string; currency: string; total: number | null; goods: string | null; done: boolean; version: number; late: boolean };
export type Shipment = { id: string; ref: string; title: string; state: string; mode: string; origin: string; destination: string; planned_on: string; forecast_on: string; arrived_on: string | null; coordinator: string | null; carrier_ref: string | null; late: boolean; goods: string | null; papers_open: number };
export type Payment = { id: string; ref: string; kind: string; state: string; amount: number; currency: string; to: string | null; reason: string; hold_reason: string | null; paid_on: string | null; bank_ref: string | null; project: string | null; step: string | null; order_id: string | null; order: string | null; created_at: string; unused: number | null;
  advance: { id: string; ref: string; state: string; balance: number; settle_by: string; late: boolean } | null };
export type BuyCase = { id: string; ref: string; kind: string; title: string; state: string; owner: string | null; due_on: string; late: boolean; quantity: number | null; remedy: string | null; order_id: string; order: string | null; supplier: string; project: string | null; currency: string; opened_at: string; next_contact: string | null; amount: number | null };
export type Settlement = { id: string; ref: string; kind: string; state: string; amount: number; currency: string; category: string; supplier: string | null; receipt_no: string | null; spent_on: string; method: string | null; original: boolean; person: string | null; quantity: number | null; line: string | null; unit: string | null; note: string | null;
  decision_note: string | null; decided_by: string | null; document: Doc | null; payment_id: string | null; order_id: string | null; order: string | null; repaid: boolean; can_check: boolean };
export type Budget = { id: string; ref: string; name: string; kind: string; project: string | null; package: string | null; tax_basis: string; state: string; version: number; amount: number; currency: string; exposure: number; recognised: number; open: number; available: number };
export type Invoice = { id: string; ref: string; number: string; supplier: string; issued_on: string; due_on: string | null; currency: string; amount: number; matched: number; open: number; state: string; note: string | null; order_id: string | null; order: string | null; shipment_id: string | null; charge: string | null; duplicate_of: { ref: string; number: string; order_id: string | null } | null; document: Doc | null; created_by_id: string;
  lines: Array<{ what: string; unit: string; quantity: number; amount: number; matched_quantity: number | null; matched_amount: number | null }>; applied: Array<{ source: string; amount: number }>; review?: Approval | null };
export type Step = { id: string; name: string; kind: string; days: number; working_days: boolean; beside: boolean; planned_on: string | null; forecast_on: string | null; actual_on: string | null; reported_quantity: number | null; carrier_ref: string | null; note: string | null; document: Doc | null; updated_by: string | null; updated_at: string | null; mine: boolean; latest_start: string | null; latest_finish: string | null; float: number | null };
export type Landed = { currency: string; total: number; provisional: boolean; lines: Array<{ line_id: string; order: string | null; what: string; unit: string; quantity: number; goods: number; charges: Record<string, number>; total: number; per_unit: number | null }> };

export type BuyingOverview = {
  me: BuyMe; today: string; needs?: Need[]; rounds?: Round[]; orders?: Order[]; shipments?: Shipment[]; payments?: Payment[]; checks?: Settlement[]; cases?: BuyCase[]; settlements?: Settlement[]; invoices?: Invoice[]; budgets?: Budget[];
  requests?: Array<{ id: string; ref: string; title: string; state: string; project: string | null; requester: string | null; mine: boolean; created_at: string; lines: Need[] }>;
  suppliers?: Array<{ id: string; ref: string; name: string; legal_name: string; kind: string; country: string | null; products: string | null; is_active: boolean; payee: string; orders: number; problems: number }>;
};

export type NeedLine = Need & {
  stage: string; specification: string; item_id: string | null; item_ref: string | null; package_id: string | null; package: string | null; budget_id: string | null; budget: string | null; boq_ref: string | null; boq_quantity: number | null; beyond_reason: string | null; latest_on: string | null; lead_days: number | null; delay_effect: string | null;
  est_amount?: number | null; est_currency?: string | null; suggested: string | null; sole_reason: string | null; overlap_reason: string | null; routine_reason: string | null; cancel_reason?: string | null; spec: Doc | null; spec_document_id: string | null; demand: { id: string; ref: string } | null; approval: Approval | null;
  orders: Array<{ order_id: string; po_no: string | null; state: string; supplier: string; supply_id: string | null; quantity: number; expected_on: string | null; late: boolean; plan: string | null; plan_note: string | null; accepted: number; readable: boolean }>;
  inbound: Array<{ supply_id: string; ref: string; supplier: string; quantity: number; expected_on: string | null; late: boolean; plan: string | null; plan_note: string | null; readable: boolean }>;
  inbound_options: Array<{ value: string; label: string }>; free_stock: number | null;
};
export type RequestDetail = {
  me: BuyMe; lines: NeedLine[]; history: HistoryEvent[]; can: Rights;
  request: { id: string; ref: string; title: string; purpose: string; state: string; project_id: string | null; project: string | null; project_open: boolean; location_id: string | null; place: string | null; site_contact: string | null; access_note: string | null; receiver_id: string | null; receiver: string | null; alternate_id: string | null; alternate: string | null; requester: string | null };
};

export type Instruction = {
  id: string; version: number; min_offers: number; suppliers: Array<{ supplier_id: string; supplier: string; rule: string }>; partial_ok: boolean; alternatives_ok: boolean; currency: string; rates: Array<{ currency: string; rate: number; on: string; source: string }>; tax_basis: string; delivery_point: string; terms: string | null; budget_basis: string;
  respond_by: string; compare_by: string | null; accountant_id: string; accountant: string | null; backup_id: string | null; backup: string | null; escalate_to: string | null; escalate: string | null; exception_kind: string | null; exception_reason: string | null; review_on: string | null; state: string;
};
export type Comparison = { goods: number; extra: number; total: number; currency: string; rate: number | null; compare_currency: string; compare_total: number | null; estimated: boolean; unknown: string | null; all_lines: boolean; full_quantity: boolean; tax_matches: boolean };
export type OfferLine = { id: string; round_line_id: string; model: string; substitute: boolean; units: number; unit_name: string; factor: number; pack: number; min_units: number; unit_price: number | null; tech_state: string; tech_note: string | null; tech_by: string | null; decided_by: string | null; eligible: boolean; need: string; unit: string; must_buy: number; asked: number };
export type Offer = {
  id: string; ref: string; supplier_id: string; supplier: string; revision_no: number; is_current: boolean; withdrawn_reason: string | null; quote_no: string; issued_on: string; expires_on: string | null; expired: boolean; arrives_on: string | null; date_basis: string | null; warranty: string | null; exclusions: string | null; extract: Doc | null; assessable: boolean; document: Doc | null;
  currency: string; tax_basis: string; discount: number | null; costs: Array<{ kind: string; status: string; amount?: number; payee: string }> | null; payment_terms: string | null; delivery_point: string | null; comparison: Comparison | null; review: Approval | null; lines: OfferLine[];
};
export type RoundDetail = {
  me: BuyMe; round: Round & { project_id: string | null; project_open: boolean; close_reason: string | null; created_by_name: string | null }; instruction: Instruction | null; proposed: Instruction | null; review: Approval | null; missing: Array<{ supplier_id: string; supplier: string; rule: string; declined: boolean }>;
  lines: Array<{ id: string; need_id: string; need_ref: string; request_id: string; description: string; specification: string; quantity: number; unit: string; needed_on: string; technical: boolean; gap: number; changed: boolean; counts: { invited: number; responded: number; complete: number; eligible: number; needed: number | null }; spec: Doc | null }>;
  invited: Array<{ supplier_id: string; supplier: string; rule: string | null; invited_on: string | null; channel: string | null; declined_on: string | null; decline_note: string | null; offered: boolean }>;
  offers: Offer[]; orders: Order[]; place_id: string | null; history: HistoryEvent[]; can: Rights;
};

export type Money = { currency: string; total: number; paid: number; deposits: number; approved_unpaid: number; asked: number; credits: number; refunds: number; bought: number; accepted_value: number; invoiced: number; matched: number; left_to_pay: number; supplier_owes: number; paid_not_accepted: number };
export type OrderLine = { id: string; line_no: number; kind: string; description: string; unit: string; quantity: number; first_quantity: number; unit_price: number | null; total: number | null; accepted: number; supply_id: string | null; supply_open: boolean; totals: SupplyTotals | null; expected_on: string | null; passed: number; floor: number;
  acceptances: Array<{ quantity: number; period: string; deliverable: string; by: string | null; at: string; document: Doc | null }>; needs: Array<{ need: string | null; request_id: string | null; readable: boolean | null; quantity: number; needed_on: string | null }> };
export type OrderDetail = {
  me: BuyMe; can: Rights; history: HistoryEvent[]; lines: OrderLine[]; money: Money | null; landed: Landed | null; budgets: Budget[]; review: Approval | null; steps: Step[]; shipments: Shipment[]; invoices: Invoice[]; payments: Payment[]; settlements: Settlement[]; cases: BuyCase[]; issues: Array<{ code: string; text: string }>; blockers: string[];
  order: Order & { round_id: string; round_ref: string; round_open: boolean; offer_id: string; supplier_id: string; supplier_open: boolean; sees_price: boolean; needed_on: string | null; rate: number | null; budget_currency: string; rationale: string; surplus_reason: string | null; estimate_note: string | null; estimate_limit: number | null; estimate_owner_name: string | null; coordinator_id: string | null; coordinator: string | null; backup_id: string | null; backup: string | null;
    created_by_name: string | null; signed_by_name: string | null; warranty_owner_name: string | null; service_on: string | null; place: string | null; project_open: boolean; delivery_point: string; delivery_term: string | null; international: boolean; factory_check: boolean; needs_signature: boolean; sent_channel: string | null; sent_to: string | null; sent_on: string | null; confirm_ref: string | null; confirmed_on: string | null; hold_reason: string | null; close_note: string | null;
    sent_document: Doc | null; confirm_document: Doc | null; past_buyer_names: string | null };
  terms: Array<{ id: string; no: number; name: string; kind: string; percent: number; amount: number; condition: string | null; used: number; paid: number }> | null;
  changes: Array<{ id: string; ref: string; kind: string; state: string; reason: string; technical: boolean; created_at: string; created_by_name: string | null; document?: Doc | null; review: Approval | null }>;
  inspections: Array<{ id: string; ref: string; line_id: string; line: string; unit: string; lot: string; passed: number; failed: number; test_note: string; state: string; old: boolean; inspector: string | null; document: Doc | null; review: Approval | null }>;
  credits: Array<{ id: string; ref: string; kind: string; amount: number; currency: string; reference: string; dated_on: string; state: string; document: Doc | null; review: Approval | null; unused: number | null }>;
};

export type ShipmentDetail = {
  me: BuyMe; can: Rights; history: HistoryEvent[]; steps: Step[]; landed: Landed | null; invoices: Invoice[]; payments: Payment[]; cases: BuyCase[];
  shipment: Shipment & { forwarder: string | null; coordinator_id: string; backup_id: string | null; backup: string | null; processor_id: string | null; processor: string | null; dispatched_on: string | null; release_note: string | null; released_by_name: string | null };
  lots: Array<{ id: string; line_id: string; quantity: number; replacement: boolean; marks: string; packages: number | null; net_kg: number | null; gross_kg: number | null; volume_m3: number | null; handling: string | null; what: string; unit: string; order_id: string; po_no: string | null; supplier: string; order_open: boolean; supply_id: string | null; supply_open: boolean; totals: SupplyTotals | null; factory_check: boolean; passed: number }>;
  papers: Array<{ id: string; name: string; state: string; source: string | null; effective_on: string | null; note: string | null; document: Doc | null; checked_by_name: string | null; checked_at: string | null }>;
  charges: Array<{ id: string; ref: string; kind: string; description: string; stage: string; amount: number; currency: string; rate: number; basis: string; line_id: string | null; supplier_id: string | null; supplier: string | null; state: string; recoverable: boolean; override_reason: string | null; replaces: string | null; document: Doc | null; review: Approval | null; requested: number; shares: Array<{ what: string; amount: number }> }> | null;
};
export type SupplierDetail = {
  me: BuyMe; can: Rights; history: HistoryEvent[]; orders: Order[]; cases: BuyCase[]; record: { closed: number; lines: number; late: number };
  supplier: { id: string; ref: string; name: string; legal_name: string; trading_name: string | null; original_name: string | null; kind: string; country: string | null; contact: string | null; products: string | null; warranty_note: string | null; related_to: string | null; related: string | null; is_active: boolean; payee_hold: string | null };
  payees: Array<{ id: string; version: number; beneficiary: string; bank: string; account: string; currency: string; confirmed_with: string; state: string; created_at: string; created_by_name: string | null; document: Doc | null; review: Approval | null }> | null;
};
export type BudgetDetail = {
  me: BuyMe; can: Rights; budget: Budget & { project_id: string | null; package_id: string | null };
  versions: Array<{ version: number; amount: number; reason: string; set_by_name: string | null; set_at: string; document: Doc | null }>;
  postings: Array<{ id: number; kind: string; amount: number; reason: string; posted_at: string; actor: string | null; order_id: string | null; order: string | null }>;
};
export type PaymentDetail = {
  me: BuyMe; can: Rights; history: HistoryEvent[]; review: Approval | null; check: Approval | null; settlements: Settlement[]; lines: Array<{ value: string; label: string }>;
  payment: Payment & { project_id: string | null; fee: number | null; created_by_name: string | null; reported_by_name: string | null; document: Doc | null; proof: Doc | null; invoice: string | null; shipment_id: string | null; charge: string | null; order_open: boolean };
  payee: { beneficiary: string; bank: string; account: string; currency: string; state: string } | null;
  advance: { id: string; ref: string; state: string; amount: number; currency: string; purpose: string; settle_by: string; over_reason: string | null; holder: string | null; balance: number; waiting: number } | null;
};
export type CaseDetail = {
  me: BuyMe; can: Rights; history: HistoryEvent[]; owed: number | null; review: Approval | null; credits: Array<{ ref: string; kind: string; amount: number; currency: string; state: string; reference: string }>;
  case: BuyCase & { project_id: string | null; line_id: string | null; remedy_note: string | null; resolution: string | null; opened_by_name: string | null; closed_by_name: string | null; document: Doc | null; line: string | null; unit: string | null; supply_id: string | null; supply_open: boolean; totals: SupplyTotals | null; order_open: boolean; shipment: { id: string; ref: string } | null };
};
export type ProjectBuying = {
  me: BuyMe; can: Rights; project: { id: string; ref: string | null; name: string; stage: string; is_paused: boolean }; needs: Need[]; rounds: Round[]; orders: Order[]; shipments: Shipment[]; cases: BuyCase[]; budgets: Budget[]; blockers: Array<{ text: string; type: string; id: string; open: boolean }>;
};
export type BuyingReport = {
  done: Array<{ action: string; ref: string; by: string | null; at: string }>; to_buy: Array<{ ref: string; item: string; unit: string; gap: number; late: number; needed_on: string }>; orders: Order[]; cases: BuyCase[];
};

export const SUPPLIER_KINDS: Record<string, string> = { manufacturer: 'Manufacturer', intermediary: 'Intermediary', trader: 'Trader', service: 'Service company', authority: 'Authority' };
export const RULES: Record<string, string> = { may: 'May be asked', invite: 'Must be asked', offer: 'A valid offer is required' };
export const EXCEPTIONS: Record<string, string> = { single_source: 'Only one source', emergency: 'Emergency', no_response: 'Suppliers did not answer', excused: 'A required supplier is excused', other: 'Other reason' };
export const TAX: Record<string, string> = { included: 'Tax included', excluded: 'Tax not included', unknown: 'Not stated' };
export const COSTS: Record<string, string> = { packing: 'Packing', delivery: 'Delivery', installation: 'Installation', customs: 'Customs', tax: 'Tax', bank: 'Bank costs', other: 'Other' };
export const COST_STATES: Record<string, string> = { included: 'Included in the price', known: 'Known amount', estimate: 'Estimate', unknown: 'Unknown' };
export const TERM_KINDS: Record<string, string> = { deposit: 'Deposit, before delivery', dispatch: 'Before the goods leave the factory', receipt: 'After acceptance and invoice', other: 'Other condition' };
export const STEP_KINDS: Record<string, string> = { sample: 'Sample', production: 'Production', inspection: 'Factory inspection', packing: 'Packing', collection: 'Collection', transport: 'Transport', documents: 'Documents', clearance: 'Customs clearance', inland: 'Inland transport', other: 'Other' };
export const MODES: Record<string, string> = { road: 'Road', sea: 'Sea', air: 'Air', courier: 'Courier', mixed: 'More than one' };
export const CHARGES: Record<string, string> = { freight: 'Freight', insurance: 'Insurance', assessment: 'Customs assessment', clearance: 'Clearance', handling: 'Handling', inland: 'Inland transport', tax: 'Tax', other: 'Other' };
export const STAGES: Record<string, string> = { estimate: 'Estimate', forecast: 'Forecast', actual: 'Actual, with invoice' };
export const BASES: Record<string, string> = { weight: 'By weight', volume: 'By volume', value: 'By value', packages: 'By packages', direct: 'One line only' };
export const CASE_KINDS: Record<string, string> = { shortage: 'Too few', rejected: 'Rejected goods', excess: 'Too many', damage: 'Damage', delay: 'Late', difference: 'Not as ordered', recovery: 'Money to get back', other: 'Other' };
export const REMEDIES: Record<string, string> = { replacement: 'Replacement', return: 'Return to the supplier', concession: 'Accept as it is', credit: 'Credit', refund: 'Refund', cancellation: 'Cancel this part', none: 'Nothing is due' };
export const PLANS: Record<string, string> = { expedite: 'Speed it up', transfer: 'Use stock from another place', resequence: 'Change the order of work', replace: 'Buy the same from somebody else' };
export const PRIORITIES: Record<string, string> = { normal: 'Normal', urgent: 'Urgent' };
export const PAYMENT_KINDS: Record<string, string> = { supplier: 'Supplier', charge: 'Shipment charge', advance: 'Advance', repayment: 'Repayment', claim: 'Repayment' };
export const METHODS: Record<string, string> = { cash: 'Cash', transfer: 'Bank transfer', card: 'Card', mobile: 'Mobile money' };
export const EXPENSES: Record<string, string> = { goods: 'Goods of the order', transport: 'Transport', fee: 'Fee', other: 'Other' };
export const DIFFERENCES: Record<string, string> = { quantity: 'Quantity', price: 'Price', model: 'Model or specification', 'delivery date': 'Delivery date', payment: 'Payment terms', other: 'Other' };
export const TECH_RESULTS: Record<string, string> = { compliant: 'Meets the specification', clarify: 'Needs an answer from the supplier', substitute: 'Other model, not acceptable as it is', accepted: 'Other model, acceptable', failed: 'Does not meet it' };
