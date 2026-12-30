// Plain-language labels for stored state values. Colour is never the only signal: the label
// is always printed next to it (Vol 12 p.20).
export type Tone = 'neutral' | 'ok' | 'warn' | 'danger' | 'info' | 'gold';

type Entry = { label: string; tone: Tone };

const TASK: Record<string, Entry> = {
  draft: { label: 'Draft', tone: 'neutral' },
  requested: { label: 'Requested', tone: 'info' },
  assigned: { label: 'Assigned', tone: 'info' },
  ready: { label: 'Ready', tone: 'info' },
  active: { label: 'In progress', tone: 'info' },
  blocked: { label: 'On hold', tone: 'danger' },
  review: { label: 'In review', tone: 'warn' },
  correction: { label: 'Correction needed', tone: 'danger' },
  approved: { label: 'Approved', tone: 'ok' },
  closed: { label: 'Closed', tone: 'ok' },
  declined: { label: 'Declined', tone: 'neutral' },
  cancelled: { label: 'Cancelled', tone: 'neutral' },
};

const PROJECT: Record<string, Entry> = {
  draft: { label: 'Draft', tone: 'neutral' },
  intake: { label: 'Intake', tone: 'info' },
  pursuit: { label: 'Pursuit', tone: 'info' },
  submitted: { label: 'Offer submitted', tone: 'warn' },
  awarded: { label: 'Awarded, agreement pending', tone: 'info' },
  mobilizing: { label: 'Mobilizing', tone: 'info' },
  executing: { label: 'Executing', tone: 'ok' },
  testing: { label: 'Testing', tone: 'warn' },
  aftercare: { label: 'Aftercare', tone: 'info' },
  closed: { label: 'Closed', tone: 'neutral' },
  unsuccessful: { label: 'Unsuccessful', tone: 'neutral' },
  terminated: { label: 'Terminated', tone: 'danger' },
};

const APPROVAL: Record<string, Entry> = {
  open: { label: 'Waiting for decision', tone: 'warn' },
  approved: { label: 'Approved', tone: 'ok' },
  returned: { label: 'Returned for correction', tone: 'danger' },
  refused: { label: 'Refused', tone: 'danger' },
  cancelled: { label: 'Cancelled', tone: 'neutral' },
  invalidated: { label: 'Invalidated', tone: 'neutral' },
};

const GATE: Record<string, Entry> = {
  waiting: { label: 'Not yet open', tone: 'neutral' },
  pending: { label: 'Waiting for decision', tone: 'warn' },
  held: { label: 'Held', tone: 'danger' },
  approved: { label: 'Approved', tone: 'ok' },
  returned: { label: 'Returned', tone: 'danger' },
  refused: { label: 'Refused', tone: 'danger' },
  cancelled: { label: 'Cancelled', tone: 'neutral' },
};

const REVISION: Record<string, Entry> = {
  draft: { label: 'Draft', tone: 'neutral' },
  registered: { label: 'Registered', tone: 'info' },
  submitted: { label: 'In review', tone: 'warn' },
  approved: { label: 'Approved', tone: 'ok' },
  returned: { label: 'Returned', tone: 'danger' },
  refused: { label: 'Refused', tone: 'danger' },
};

const RECORD: Record<string, Entry> = {
  draft: { label: 'Draft', tone: 'neutral' },
  submitted: { label: 'In review', tone: 'warn' },
  recorded: { label: 'Recorded', tone: 'ok' },
  approved: { label: 'Approved', tone: 'ok' },
  returned: { label: 'Returned for correction', tone: 'danger' },
  refused: { label: 'Refused', tone: 'danger' },
  void: { label: 'Void', tone: 'neutral' },
};

const REPORT_INPUT: Record<string, Entry> = {
  complete: { label: 'Complete', tone: 'ok' },
  pending_review: { label: 'Log awaiting review', tone: 'warn' },
  update_missing: { label: 'Update missing', tone: 'danger' },
  no_activity_confirmed: { label: 'No activity confirmed', tone: 'neutral' },
  not_required: { label: 'No update due', tone: 'neutral' },
  unavailable: { label: 'A source could not be read', tone: 'danger' },
};
const REPORT_DAY: Record<string, Entry> = {
  open: { label: 'Closes at 18:00', tone: 'neutral' }, running: { label: 'Being produced', tone: 'neutral' }, ok: { label: 'All published', tone: 'ok' }, gaps: { label: 'Reports missing', tone: 'danger' }, absent: { label: 'Daily run absent', tone: 'danger' }, unknown: { label: 'Not checked yet', tone: 'warn' },
};
const REPORT_FIX: Record<string, Entry> = { open: { label: 'Waiting for a decision', tone: 'warn' }, accepted: { label: 'Corrected', tone: 'ok' }, declined: { label: 'Not changed', tone: 'neutral' } };
const RESULT: Record<string, Entry> = {
  on_time: { label: 'On time', tone: 'ok' }, late: { label: 'Late', tone: 'danger' }, missing: { label: 'Not delivered', tone: 'danger' }, excluded: { label: 'Not counted', tone: 'neutral' }, unresolved: { label: 'Disputed', tone: 'warn' },
  accepted: { label: 'Accepted at first review', tone: 'ok' }, returned: { label: 'Returned at first review', tone: 'warn' }, waiting: { label: 'Waiting for the reviewer', tone: 'neutral' },
};
const REVIEW: Record<string, Entry> = { prepared: { label: 'Not shared yet', tone: 'neutral' }, shared: { label: 'With the employee', tone: 'warn' }, discussed: { label: 'Discussed', tone: 'warn' }, finalized: { label: 'Finished', tone: 'ok' }, reopened: { label: 'Reopened', tone: 'warn' } };
const CHALLENGE: Record<string, Entry> = { open: { label: 'Waiting for a decision', tone: 'warn' }, upheld: { label: 'Upheld', tone: 'ok' }, partly: { label: 'Partly upheld', tone: 'ok' }, declined: { label: 'Declined', tone: 'neutral' } };
const FIGURE_ROW: Record<string, Entry> = { counted: { label: 'Counts', tone: 'neutral' }, missed: { label: 'Not met', tone: 'neutral' }, undated: { label: 'No date', tone: 'warn' }, waiting: { label: 'Still waiting', tone: 'neutral' }, excluded: { label: 'Not counted', tone: 'neutral' }, unresolved: { label: 'Needs a check', tone: 'warn' }, unavailable: { label: 'Not available', tone: 'warn' } };

const LOG: Record<string, Entry> = {
  submitted: { label: 'Awaiting review', tone: 'warn' },
  accepted: { label: 'Accepted', tone: 'ok' },
  returned: { label: 'Returned', tone: 'danger' },
};

const RENEWAL: Record<string, Entry> = {
  unverified: { label: 'Not verified', tone: 'warn' },
  active: { label: 'Verified', tone: 'ok' },
  ended: { label: 'Ended', tone: 'neutral' },
};

const RENEWAL_CASE: Record<string, Entry> = {
  open: { label: 'In preparation', tone: 'info' },
  filed: { label: 'Filed, awaiting decision', tone: 'warn' },
  review: { label: 'With the verifier', tone: 'warn' },
  returned: { label: 'Correction needed', tone: 'danger' },
  renewed: { label: 'Renewed', tone: 'ok' },
  ended: { label: 'Ended', tone: 'neutral' },
};

const RENEWAL_SOURCE: Record<string, Entry> = {
  incomplete: { label: 'Incomplete', tone: 'danger' },
  pending: { label: 'Awaiting verification', tone: 'warn' },
  verified: { label: 'Verified', tone: 'ok' },
  returned: { label: 'Returned', tone: 'danger' },
  superseded: { label: 'Replaced', tone: 'neutral' },
};

const CUSTODY: Record<string, Entry> = {
  in_store: { label: 'In store', tone: 'ok' },
  checked_out: { label: 'Checked out', tone: 'info' },
  in_transfer: { label: 'In transfer', tone: 'info' },
  external: { label: 'With an outside office', tone: 'warn' },
  lost: { label: 'Lost', tone: 'danger' },
};

const REQUIREMENT: Record<string, Entry> = {
  draft: { label: 'To confirm', tone: 'warn' },
  confirmed: { label: 'Confirmed', tone: 'ok' },
  withdrawn: { label: 'Withdrawn', tone: 'neutral' },
};

const DESIGN_INPUT: Record<string, Entry> = {
  missing: { label: 'Missing', tone: 'danger' },
  assumed: { label: 'Assumed, not verified', tone: 'warn' },
  verified: { label: 'Verified', tone: 'ok' },
};

const RFI: Record<string, Entry> = {
  open: { label: 'Waiting for an answer', tone: 'warn' },
  answered: { label: 'Answered, to assess', tone: 'info' },
  settled: { label: 'Settled', tone: 'ok' },
  withdrawn: { label: 'Withdrawn', tone: 'neutral' },
};

const IMPACT: Record<string, Entry> = {
  awaiting: { label: 'To assess', tone: 'warn' },
  affected: { label: 'Affected', tone: 'danger' },
  unaffected: { label: 'Not affected', tone: 'neutral' },
};

const SUBMITTAL: Record<string, Entry> = {
  draft: { label: 'Draft', tone: 'neutral' },
  review: { label: 'With the technical authority', tone: 'warn' },
  approved: { label: 'Approved', tone: 'ok' },
  returned: { label: 'Returned', tone: 'danger' },
  refused: { label: 'Refused', tone: 'danger' },
  replaced: { label: 'Replaced', tone: 'neutral' },
};

const LOT: Record<string, Entry> = {
  planned: { label: 'Not released', tone: 'neutral' },
  producing: { label: 'In production', tone: 'info' },
  complete: { label: 'Complete', tone: 'ok' },
  cancelled: { label: 'Cancelled', tone: 'neutral' },
};

const LIFE: Record<string, Entry> = {
  draft: { label: 'Source not verified', tone: 'warn' },
  verified: { label: 'Source verified', tone: 'ok' },
};

const ACTIVITY: Record<string, Entry> = {
  planned: { label: 'Not started', tone: 'neutral' },
  active: { label: 'In progress', tone: 'info' },
  complete: { label: 'Complete', tone: 'ok' },
  cancelled: { label: 'Cancelled', tone: 'neutral' },
};

const PROGRESS_ENTRY: Record<string, Entry> = {
  reported: { label: 'Awaiting acceptance', tone: 'warn' },
  accepted: { label: 'Accepted', tone: 'ok' },
  returned: { label: 'Returned', tone: 'danger' },
};

const QUALITY_POINT: Record<string, Entry> = {
  proposed: { label: 'To confirm', tone: 'warn' },
  active: { label: 'Required', tone: 'info' },
  excluded: { label: 'Excluded', tone: 'neutral' },
};

const INSPECTION: Record<string, Entry> = {
  requested: { label: 'Requested', tone: 'info' },
  scheduled: { label: 'Planned', tone: 'info' },
  pending: { label: 'Awaiting decision', tone: 'warn' },
  cancelled: { label: 'Cancelled', tone: 'neutral' },
  accepted: { label: 'Accepted', tone: 'ok' },
  partial: { label: 'Partly accepted', tone: 'warn' },
  failed: { label: 'Failed', tone: 'danger' },
  not_performed: { label: 'Not performed', tone: 'neutral' },
};

const DEFECT: Record<string, Entry> = {
  reported: { label: 'Reported', tone: 'danger' },
  contained: { label: 'Contained', tone: 'warn' },
  correcting: { label: 'Being corrected', tone: 'info' },
  ready: { label: 'To reinspect', tone: 'info' },
  concession: { label: 'Concession requested', tone: 'warn' },
  closed: { label: 'Closed', tone: 'ok' },
  no_defect: { label: 'No defect found', tone: 'neutral' },
};

const POSITION: Record<string, Entry> = {
  open: { label: 'Not fitted', tone: 'neutral' },
  reported: { label: 'Fitted, to verify', tone: 'warn' },
  failed: { label: 'Failed', tone: 'danger' },
  verified: { label: 'Verified, to count', tone: 'info' },
  accepted: { label: 'Accepted', tone: 'ok' },
  removed: { label: 'Removed', tone: 'neutral' },
};

const FRONT: Record<string, Entry> = {
  open: { label: 'Open', tone: 'info' },
  closed: { label: 'Closed', tone: 'neutral' },
};

const HANDOVER: Record<string, Entry> = {
  preparing: { label: 'In preparation', tone: 'info' },
  review: { label: 'With the technical authority', tone: 'warn' },
  approved: { label: 'Ready for the client', tone: 'info' },
  accepted: { label: 'Accepted by the client', tone: 'ok' },
};

const HANDOVER_ITEM: Record<string, Entry> = {
  missing: { label: 'Missing', tone: 'danger' },
  provided: { label: 'To check', tone: 'warn' },
  verified: { label: 'Checked', tone: 'ok' },
  not_applicable: { label: 'Does not apply', tone: 'neutral' },
};

const STOCK_STATUS: Record<string, Entry> = {
  inspection: { label: 'To inspect', tone: 'warn' },
  accepted: { label: 'Accepted', tone: 'ok' },
  quarantine: { label: 'On hold', tone: 'danger' },
  rejected: { label: 'Rejected', tone: 'danger' },
  issued: { label: 'With a person', tone: 'info' },
  transit: { label: 'On the way', tone: 'warn' },
  repair: { label: 'Away for repair', tone: 'warn' },
  installed: { label: 'Installed', tone: 'ok' },
  gone: { label: 'No longer with us', tone: 'neutral' },
};

const STOCK_ITEM: Record<string, Entry> = {
  provisional: { label: 'Not approved yet', tone: 'warn' },
  review: { label: 'With the reviewer', tone: 'warn' },
  active: { label: 'In use', tone: 'ok' },
  retired: { label: 'Retired', tone: 'neutral' },
  closed: { label: 'Closed', tone: 'neutral' },
};

const STOCK_RECORD: Record<string, Entry> = {
  open: { label: 'Open', tone: 'info' },
  covered: { label: 'Reserved', tone: 'ok' },
  closed: { label: 'Closed', tone: 'neutral' },
  cancelled: { label: 'Cancelled', tone: 'neutral' },
};

const STOCK_ISSUE: Record<string, Entry> = {
  sent: { label: 'Not confirmed by the holder', tone: 'warn' },
  held: { label: 'With the holder', tone: 'info' },
  checking: { label: 'Waiting for a check', tone: 'warn' },
  cleared: { label: 'Settled', tone: 'ok' },
};

const STOCK_TRANSFER: Record<string, Entry> = {
  requested: { label: 'Waiting for decision', tone: 'warn' },
  authorized: { label: 'Agreed, to send', tone: 'info' },
  sent: { label: 'On the way', tone: 'info' },
  closed: { label: 'Settled', tone: 'ok' },
  cancelled: { label: 'Cancelled', tone: 'neutral' },
};

const STOCK_SERVICE: Record<string, Entry> = {
  open: { label: 'To arrange', tone: 'warn' },
  away: { label: 'Away', tone: 'info' },
  back: { label: 'Back, to test', tone: 'info' },
  closed: { label: 'Closed', tone: 'ok' },
  cancelled: { label: 'Cancelled', tone: 'neutral' },
};

const STOCK_ZONE: Record<string, Entry> = {
  assigned: { label: 'Not counted yet', tone: 'warn' },
  counted: { label: 'Counted', tone: 'ok' },
  empty: { label: 'Checked, empty', tone: 'ok' },
  inaccessible: { label: 'Could not be reached', tone: 'danger' },
};

const STOCK_LINE: Record<string, Entry> = {
  open: { label: 'Counted', tone: 'info' },
  review: { label: 'With the reviewers', tone: 'warn' },
  posted: { label: 'Settled', tone: 'ok' },
  excluded: { label: 'Set aside', tone: 'neutral' },
};

const STOCK_CHANGE: Record<string, Entry> = {
  review: { label: 'Waiting for decision', tone: 'warn' },
  posted: { label: 'Approved and recorded', tone: 'ok' },
  approved: { label: 'Approved, to release', tone: 'info' },
  done: { label: 'Released', tone: 'ok' },
  returned: { label: 'Not approved', tone: 'danger' },
};

const STOCK_CLOSING: Record<string, Entry> = {
  reported: { label: 'Waiting for a check', tone: 'warn' },
  accepted: { label: 'Accepted', tone: 'ok' },
  refused: { label: 'Refused', tone: 'danger' },
};

const STOCK_VALUE: Record<string, Entry> = {
  verified: { label: 'Verified cost', tone: 'ok' },
  provisional: { label: 'Estimate', tone: 'warn' },
  pending: { label: 'Not known yet', tone: 'danger' },
  outside: { label: 'Belongs to others', tone: 'neutral' },
};

const BUY_NEED: Record<string, Entry> = {
  draft: { label: 'Draft', tone: 'neutral' },
  sent: { label: 'Sent', tone: 'info' },
  review: { label: 'With the technical approver', tone: 'warn' },
  returned: { label: 'To correct', tone: 'danger' },
  to_buy: { label: 'To buy', tone: 'info' },
  at_risk: { label: 'Comes too late', tone: 'danger' },
  sourcing: { label: 'Offers asked', tone: 'info' },
  ordered: { label: 'Ordered', tone: 'info' },
  covered: { label: 'Covered', tone: 'ok' },
  cancelled: { label: 'Cancelled', tone: 'neutral' },
};

const BUY_ROUND: Record<string, Entry> = {
  draft: { label: 'Draft', tone: 'neutral' },
  review: { label: 'With Finance', tone: 'warn' },
  returned: { label: 'To correct', tone: 'danger' },
  open: { label: 'Collecting offers', tone: 'info' },
  awarded: { label: 'Ordered', tone: 'ok' },
  cancelled: { label: 'Stopped', tone: 'neutral' },
};

const BUY_TECH: Record<string, Entry> = {
  pending: { label: 'To check', tone: 'warn' },
  review: { label: 'With the technical approver', tone: 'warn' },
  compliant: { label: 'Meets the specification', tone: 'ok' },
  clarify: { label: 'Question open', tone: 'warn' },
  substitute: { label: 'Other model, not decided', tone: 'warn' },
  accepted: { label: 'Other model accepted', tone: 'ok' },
  failed: { label: 'Does not meet it', tone: 'danger' },
  not_needed: { label: 'No technical check needed', tone: 'neutral' },
};

const BUY_ORDER: Record<string, Entry> = {
  review: { label: 'With Finance', tone: 'warn' },
  returned: { label: 'To correct', tone: 'danger' },
  approved: { label: 'Approved, not sent', tone: 'info' },
  placed: { label: 'Sent, not confirmed', tone: 'info' },
  confirmed: { label: 'Confirmed', tone: 'ok' },
  held: { label: 'Supplier changed it', tone: 'danger' },
  closed: { label: 'Closed', tone: 'neutral' },
  cancelled: { label: 'Cancelled', tone: 'neutral' },
};

const BUY_SHIPMENT: Record<string, Entry> = {
  planned: { label: 'Planned', tone: 'neutral' },
  released: { label: 'May leave', tone: 'info' },
  moving: { label: 'On the way', tone: 'info' },
  arrived: { label: 'Arrived', tone: 'ok' },
  closed: { label: 'Closed', tone: 'neutral' },
  cancelled: { label: 'Cancelled', tone: 'neutral' },
};

const BUY_PAYMENT: Record<string, Entry> = {
  review: { label: 'With Finance', tone: 'warn' },
  returned: { label: 'To correct', tone: 'danger' },
  approved: { label: 'Approved, not paid', tone: 'info' },
  held: { label: 'Stopped', tone: 'danger' },
  unclear: { label: 'Bank result unclear', tone: 'danger' },
  reported: { label: 'Paid, not checked', tone: 'warn' },
  paid: { label: 'Paid', tone: 'ok' },
  cancelled: { label: 'Cancelled', tone: 'neutral' },
  open: { label: 'To settle', tone: 'warn' },
  settled: { label: 'Settled', tone: 'ok' },
  refused: { label: 'Refused', tone: 'danger' },
};

const BUY_CHECK: Record<string, Entry> = {
  registered: { label: 'Not matched', tone: 'warn' },
  held: { label: 'Possible duplicate', tone: 'danger' },
  matched: { label: 'Matched', tone: 'ok' },
  cancelled: { label: 'Cancelled', tone: 'neutral' },
  review: { label: 'Waiting for a decision', tone: 'warn' },
  approved: { label: 'Approved', tone: 'ok' },
  returned: { label: 'Returned', tone: 'danger' },
  replaced: { label: 'Replaced', tone: 'neutral' },
  refused: { label: 'Refused', tone: 'danger' },
  reported: { label: 'To check', tone: 'warn' },
  verified: { label: 'Checked', tone: 'ok' },
  disputed: { label: 'Question open', tone: 'danger' },
  open: { label: 'Missing', tone: 'warn' },
  not_required: { label: 'Not needed', tone: 'neutral' },
  missing: { label: 'No payment details', tone: 'warn' },
  active: { label: 'In use', tone: 'ok' },
  closed: { label: 'Closed', tone: 'neutral' },
};

const BUY_CASE: Record<string, Entry> = {
  open: { label: 'Open', tone: 'danger' },
  review: { label: 'Waiting for a decision', tone: 'warn' },
  agreed: { label: 'Agreed, not finished', tone: 'warn' },
  closed: { label: 'Settled', tone: 'ok' },
};

const COM_CONTRACT: Record<string, Entry> = {
  draft: { label: 'Not checked yet', tone: 'warn' }, review: { label: 'Waiting for a decision', tone: 'warn' }, returned: { label: 'Returned', tone: 'danger' }, verified: { label: 'Checked', tone: 'ok' }, closed: { label: 'Closed', tone: 'neutral' },
};
const COM_EVENT: Record<string, Entry> = {
  new: { label: 'To review', tone: 'warn' }, open: { label: 'Open', tone: 'warn' }, closed: { label: 'Closed', tone: 'ok' }, duplicate: { label: 'Joined to another', tone: 'neutral' },
};
const COM_CLOCK: Record<string, Entry> = {
  unverified: { label: 'Start not confirmed', tone: 'danger' }, running: { label: 'Running', tone: 'warn' }, done: { label: 'Done', tone: 'ok' }, ended: { label: 'Ended', tone: 'neutral' },
};
const COM_NOTICE: Record<string, Entry> = {
  draft: { label: 'Draft', tone: 'neutral' }, review: { label: 'Waiting for a signature', tone: 'warn' }, returned: { label: 'Returned', tone: 'danger' }, signed: { label: 'Signed, delivery not proved', tone: 'warn' }, served: { label: 'Delivered', tone: 'ok' }, cancelled: { label: 'Cancelled', tone: 'neutral' },
};
const COM_OFFER: Record<string, Entry> = {
  review: { label: 'Waiting for a decision', tone: 'warn' }, returned: { label: 'Returned', tone: 'danger' }, signing: { label: 'Waiting for a signature', tone: 'warn' }, signed: { label: 'Signed, not sent', tone: 'warn' }, sent: { label: 'With the client', tone: 'warn' }, answered: { label: 'Answered', tone: 'ok' }, superseded: { label: 'Replaced', tone: 'neutral' }, cancelled: { label: 'Cancelled', tone: 'neutral' },
};
const COM_CERT: Record<string, Entry> = {
  review: { label: 'Waiting for a decision', tone: 'warn' }, returned: { label: 'Returned', tone: 'danger' }, ready: { label: 'Approved, not sent', tone: 'warn' }, applied: { label: 'With the client', tone: 'warn' }, checking: { label: 'Certificate being checked', tone: 'warn' }, certified: { label: 'Certified', tone: 'ok' }, cancelled: { label: 'Cancelled', tone: 'neutral' },
};
const COM_CHECK: Record<string, Entry> = {
  recorded: { label: 'Recorded', tone: 'neutral' }, review: { label: 'Waiting for a decision', tone: 'warn' }, returned: { label: 'Returned', tone: 'danger' }, refused: { label: 'Refused', tone: 'danger' }, replaced: { label: 'Replaced', tone: 'neutral' }, ended: { label: 'Ended', tone: 'neutral' },
  verified: { label: 'Checked', tone: 'ok' }, checked: { label: 'Checked', tone: 'ok' }, approved: { label: 'Approved', tone: 'ok' }, effective: { label: 'In force', tone: 'ok' }, applied: { label: 'Applied', tone: 'ok' }, active: { label: 'May proceed', tone: 'ok' }, live: { label: 'In force', tone: 'ok' },
  open: { label: 'Open', tone: 'warn' }, closing: { label: 'End being checked', tone: 'warn' }, closed: { label: 'Closed', tone: 'neutral' }, signing: { label: 'Waiting for our signature', tone: 'warn' }, signed: { label: 'Waiting for their signature', tone: 'warn' }, confirming: { label: 'Signatures being checked', tone: 'warn' }, reversed: { label: 'Taken back by the bank', tone: 'danger' },
};
/** What a person of the other side may do was recorded, not yet confirmed. */
const COM_PERSON: Record<string, Entry> = { ...COM_CHECK, recorded: { label: 'Authority to check', tone: 'warn' }, verified: { label: 'Authority checked', tone: 'ok' } };

const OFFICE: Record<string, Entry> = {
  draft: { label: 'Draft', tone: 'neutral' }, asked: { label: 'Waiting for a decision', tone: 'warn' }, returned: { label: 'Returned', tone: 'danger' }, open: { label: 'Open', tone: 'info' }, outside: { label: 'Waiting for others', tone: 'warn' }, check: { label: 'To confirm', tone: 'warn' },
  done: { label: 'Finished', tone: 'ok' }, refused: { label: 'Refused', tone: 'danger' }, cancelled: { label: 'Cancelled', tone: 'neutral' },
};
const PAPER: Record<string, Entry> = {
  missing: { label: 'Missing', tone: 'warn' }, submitted: { label: 'Being checked', tone: 'warn' }, returned: { label: 'Returned', tone: 'danger' }, verified: { label: 'Checked', tone: 'ok' }, replaced: { label: 'Replaced', tone: 'neutral' }, not_needed: { label: 'Not needed', tone: 'neutral' },
  proposed: { label: 'To confirm', tone: 'warn' }, active: { label: 'In force', tone: 'ok' }, stopped: { label: 'Stopped', tone: 'neutral' }, refused: { label: 'Refused', tone: 'danger' },
};

const AI_INTAKE: Record<string, Entry> = {
  review: { label: 'Received, not filed', tone: 'warn' }, returned: { label: 'Question to the sender', tone: 'danger' }, filed: { label: 'Filed', tone: 'ok' }, same: { label: 'Already on record', tone: 'ok' }, withdrawn: { label: 'Not kept', tone: 'neutral' },
};
const AI_JOB: Record<string, Entry> = {
  received: { label: 'Being prepared', tone: 'info' }, review: { label: 'To check', tone: 'warn' }, returned: { label: 'Returned', tone: 'danger' }, verified: { label: 'Checked', tone: 'info' }, applied: { label: 'Used', tone: 'ok' }, superseded: { label: 'Replaced', tone: 'neutral' }, withheld: { label: 'Not shown', tone: 'neutral' }, done: { label: 'Done', tone: 'ok' },
};
const AI_FIELD: Record<string, Entry> = {
  open: { label: 'To check', tone: 'warn' }, accepted: { label: 'Accepted', tone: 'ok' }, corrected: { label: 'Corrected', tone: 'ok' }, entered: { label: 'Entered', tone: 'ok' }, unreadable: { label: 'Cannot be read', tone: 'neutral' },
};
const AI_CHOICE: Record<string, Entry> = {
  proposed: { label: 'Waiting for a decision', tone: 'warn' }, approved: { label: 'Approved', tone: 'ok' }, refused: { label: 'Refused', tone: 'danger' }, ended: { label: 'Ended', tone: 'neutral' }, running: { label: 'Running', tone: 'ok' }, paused: { label: 'Paused', tone: 'danger' },
};

const RO_RELEASE: Record<string, Entry> = {
  preparing: { label: 'Being prepared', tone: 'info' }, deciding: { label: 'With the managers', tone: 'warn' }, hold: { label: 'On hold', tone: 'warn' }, go: { label: 'Go, not started', tone: 'ok' }, live: { label: 'In use', tone: 'ok' }, stopped: { label: 'Stopped', tone: 'danger' }, closed: { label: 'Closed', tone: 'neutral' },
};
const RO_CHECK: Record<string, Entry> = {
  open: { label: 'Not done', tone: 'neutral' }, done: { label: 'Waiting for its check', tone: 'warn' }, checked: { label: 'Checked', tone: 'ok' }, returned: { label: 'Returned', tone: 'danger' }, old: { label: 'From an earlier revision', tone: 'warn' }, out: { label: 'Left out', tone: 'neutral' },
  none: { label: 'Not run', tone: 'neutral' }, review: { label: 'Waiting for its review', tone: 'warn' }, passed: { label: 'Passed', tone: 'ok' }, fail: { label: 'Failed', tone: 'danger' }, blocked: { label: 'Could not run', tone: 'danger' }, confirmed: { label: 'Confirmed', tone: 'ok' },
};
const RO_DEFECT: Record<string, Entry> = {
  open: { label: 'Open', tone: 'danger' }, fixed: { label: 'Repaired, to test again', tone: 'warn' }, closed: { label: 'Closed', tone: 'ok' }, accepted: { label: 'Accepted for a time', tone: 'gold' }, joined: { label: 'Same as another', tone: 'neutral' },
};
const RO_LOAD: Record<string, Entry> = {
  staging: { label: 'Being prepared', tone: 'info' }, signed: { label: 'Signed, not loaded', tone: 'warn' }, loaded: { label: 'Loaded', tone: 'ok' }, cancelled: { label: 'Stopped', tone: 'neutral' },
};
const RO_ROW: Record<string, Entry> = {
  new: { label: 'Not checked', tone: 'neutral' }, ready: { label: 'Ready', tone: 'info' }, held: { label: 'Held', tone: 'danger' }, same: { label: 'Already here', tone: 'ok' }, omitted: { label: 'Left out', tone: 'neutral' }, loaded: { label: 'Loaded', tone: 'ok' },
};

const EX_UNIT: Record<string, Entry> = {
  setup: { label: 'Being prepared', tone: 'info' }, deciding: { label: 'Waiting for a decision', tone: 'gold' }, open: { label: 'Open', tone: 'ok' }, closed: { label: 'Closed', tone: 'neutral' },
};
const EX_STEP: Record<string, Entry> = {
  open: { label: 'Open', tone: 'neutral' }, done: { label: 'To be checked', tone: 'warn' }, checked: { label: 'Checked', tone: 'ok' }, returned: { label: 'Returned', tone: 'danger' },
};
const EX_REVISION: Record<string, Entry> = {
  open: { label: 'Waiting for a decision', tone: 'gold' }, returned: { label: 'Returned', tone: 'warn' }, approved: { label: 'Approved', tone: 'ok' }, rejected: { label: 'Refused', tone: 'neutral' }, deferred: { label: 'Put off', tone: 'neutral' }, replaced: { label: 'Replaced', tone: 'neutral' },
};
const WS_DEFINITION: Record<string, Entry> = {
  draft: { label: 'Draft', tone: 'neutral' }, review: { label: 'Waiting for a decision', tone: 'gold' }, returned: { label: 'Returned', tone: 'warn' }, approved: { label: 'Approved', tone: 'ok' }, withdrawn: { label: 'Withdrawn', tone: 'neutral' }, refused: { label: 'Refused', tone: 'neutral' },
};
const WS_ORDER: Record<string, Entry> = {
  draft: { label: 'Draft', tone: 'neutral' }, review: { label: 'Waiting for a decision', tone: 'gold' }, returned: { label: 'Returned', tone: 'warn' }, ready: { label: 'Ready to release', tone: 'info' }, released: { label: 'In production', tone: 'info' }, closed: { label: 'Closed', tone: 'ok' }, cancelled: { label: 'Cancelled', tone: 'neutral' },
};
const WS_UNIT: Record<string, Entry> = {
  planned: { label: 'Not started', tone: 'neutral' }, making: { label: 'In work', tone: 'info' }, ready: { label: 'To be inspected', tone: 'warn' }, held: { label: 'On hold', tone: 'danger' }, accepted: { label: 'Accepted', tone: 'ok' }, rejected: { label: 'Failed', tone: 'danger' }, scrapped: { label: 'Scrapped', tone: 'neutral' }, lost: { label: 'Lost', tone: 'danger' }, cancelled: { label: 'Cancelled', tone: 'neutral' },
};
const WS_COST: Record<string, Entry> = {
  incomplete: { label: 'Something is missing', tone: 'warn' }, draft: { label: 'Draft', tone: 'neutral' }, review: { label: 'Waiting for Finance', tone: 'gold' }, returned: { label: 'Returned', tone: 'warn' }, approved: { label: 'Approved', tone: 'ok' }, refused: { label: 'Refused', tone: 'neutral' }, replaced: { label: 'Replaced', tone: 'neutral' },
};
const SW_PRODUCT: Record<string, Entry> = {
  idea: { label: 'Idea', tone: 'neutral' }, discovery: { label: 'Discovery', tone: 'neutral' }, prototype: { label: 'Prototype', tone: 'info' }, trial: { label: 'Trial', tone: 'info' }, active: { label: 'Active', tone: 'ok' }, restricted: { label: 'Restricted', tone: 'warn' }, retired: { label: 'Retired', tone: 'neutral' },
};
const SW_WORK: Record<string, Entry> = {
  idea: { label: 'Idea', tone: 'neutral' }, funded: { label: 'Funded', tone: 'info' }, doing: { label: 'In work', tone: 'info' }, review: { label: 'To be accepted', tone: 'warn' }, done: { label: 'Done', tone: 'ok' }, dropped: { label: 'Dropped', tone: 'neutral' },
};
const SW_RELEASE: Record<string, Entry> = {
  draft: { label: 'Being prepared', tone: 'neutral' }, review: { label: 'Waiting for a decision', tone: 'gold' }, returned: { label: 'Returned', tone: 'warn' }, approved: { label: 'Released', tone: 'ok' }, reassess: { label: 'Assess again', tone: 'danger' }, paused: { label: 'Paused', tone: 'danger' }, closed: { label: 'Closed', tone: 'neutral' },
};
const CU_CUSTOMER: Record<string, Entry> = {
  checking: { label: 'To be checked', tone: 'warn' }, active: { label: 'Active', tone: 'ok' }, leaving: { label: 'Leaving', tone: 'warn' }, closed: { label: 'Closed', tone: 'neutral' },
};
const CU_GRANT: Record<string, Entry> = {
  review: { label: 'Waiting for a decision', tone: 'gold' }, returned: { label: 'Returned', tone: 'warn' }, approved: { label: 'Approved', tone: 'ok' }, active: { label: 'Active', tone: 'ok' }, ended: { label: 'Ended', tone: 'neutral' }, refused: { label: 'Refused', tone: 'neutral' },
};
const CU_SEAT: Record<string, Entry> = {
  active: { label: 'In use', tone: 'ok' }, pending: { label: 'Waiting for a seat', tone: 'warn' }, declined: { label: 'No seat free', tone: 'neutral' }, released: { label: 'Given back', tone: 'neutral' },
};
const CU_INCIDENT: Record<string, Entry> = {
  open: { label: 'Open', tone: 'danger' }, fixed: { label: 'Corrected, to be confirmed', tone: 'warn' }, closed: { label: 'Closed', tone: 'ok' }, recovered: { label: 'Works again', tone: 'ok' },
};
const EV_EVENT: Record<string, Entry> = {
  draft: { label: 'Draft', tone: 'neutral' }, review: { label: 'Waiting for a decision', tone: 'gold' }, published: { label: 'Published', tone: 'ok' }, cancelled: { label: 'Cancelled', tone: 'danger' }, closed: { label: 'Closed', tone: 'neutral' }, checking: { label: 'To be checked', tone: 'warn' }, active: { label: 'Checked', tone: 'ok' },
};
const EV_BOOKING: Record<string, Entry> = {
  held: { label: 'Held', tone: 'warn' }, confirmed: { label: 'Confirmed', tone: 'ok' }, expired: { label: 'Ran out', tone: 'neutral' }, cancelled: { label: 'Cancelled', tone: 'neutral' }, review: { label: 'Paid too late', tone: 'danger' }, open: { label: 'Open', tone: 'danger' }, accepted: { label: 'Accepted', tone: 'ok' }, declined: { label: 'Declined', tone: 'neutral' },
};
const BD_LISTING: Record<string, Entry> = {
  draft: { label: 'Draft', tone: 'neutral' }, published: { label: 'Open for offers', tone: 'ok' }, closed: { label: 'To be reviewed', tone: 'warn' }, awarded: { label: 'Awarded', tone: 'ok' }, no_award: { label: 'No award', tone: 'neutral' }, cancelled: { label: 'Cancelled', tone: 'neutral' },
};
const BD_BID: Record<string, Entry> = {
  valid: { label: 'Valid', tone: 'ok' }, rejected: { label: 'Not valid', tone: 'danger' }, withdrawn: { label: 'Withdrawn', tone: 'neutral' }, disqualified: { label: 'Excluded', tone: 'danger' },
};
const BD_CHECK: Record<string, Entry> = {
  checking: { label: 'To be checked', tone: 'warn' }, active: { label: 'Checked', tone: 'ok' }, blocked: { label: 'Blocked', tone: 'danger' }, review: { label: 'Waiting for a decision', tone: 'gold' }, returned: { label: 'Returned', tone: 'warn' }, approved: { label: 'Approved', tone: 'ok' }, refused: { label: 'Refused', tone: 'neutral' }, open: { label: 'Open', tone: 'info' }, closed: { label: 'Closed', tone: 'ok' },
};
const ES_BUILD: Record<string, Entry> = {
  proposed: { label: 'Proposed', tone: 'neutral' }, designed: { label: 'Designed', tone: 'neutral' }, building: { label: 'Being built', tone: 'info' }, inspected: { label: 'Inspected', tone: 'info' }, correcting: { label: 'Being corrected', tone: 'warn' }, accepted: { label: 'Accepted', tone: 'ok' }, handed_over: { label: 'Handed over', tone: 'ok' },
};
const ES_SALE: Record<string, Entry> = {
  unavailable: { label: 'Not for sale', tone: 'neutral' }, available: { label: 'Available', tone: 'ok' }, held: { label: 'Held', tone: 'warn' }, allocated: { label: 'Allocated', tone: 'gold' },
};
const ES_HOLD: Record<string, Entry> = {
  asked: { label: 'Waiting for a decision', tone: 'gold' }, refused: { label: 'Refused', tone: 'neutral' }, held: { label: 'Held', tone: 'warn' }, allocated: { label: 'Allocated', tone: 'ok' }, released: { label: 'Released', tone: 'neutral' }, expired: { label: 'Ran out', tone: 'neutral' }, cancelled: { label: 'Cancelled', tone: 'neutral' },
};
const ES_PAYMENT: Record<string, Entry> = {
  due: { label: 'Due', tone: 'neutral' }, received: { label: 'Received', tone: 'ok' }, review: { label: 'With Finance', tone: 'danger' }, settled: { label: 'Settled', tone: 'ok' },
};
const ES_CHANGE: Record<string, Entry> = {
  asked: { label: 'To be reviewed', tone: 'warn' }, priced: { label: 'Priced', tone: 'info' }, review: { label: 'Waiting for a decision', tone: 'gold' }, approved: { label: 'Approved, drawing to issue', tone: 'info' }, refused: { label: 'Refused', tone: 'neutral' }, issued: { label: 'Drawing issued', tone: 'ok' },
};
const SP_ZONE: Record<string, Entry> = {
  open: { label: 'Open', tone: 'info' }, accepted: { label: 'Accepted', tone: 'ok' },
};
const SP_INTERFACE: Record<string, Entry> = {
  open: { label: 'To be handed over', tone: 'neutral' }, submitted: { label: 'To be checked', tone: 'warn' }, returned: { label: 'Returned', tone: 'danger' }, verified: { label: 'Verified', tone: 'ok' },
};
const SP_CONFIG: Record<string, Entry> = {
  checking: { label: 'Checks open', tone: 'warn' }, verified: { label: 'Verified', tone: 'ok' }, replaced: { label: 'Earlier setup', tone: 'neutral' },
};
const SP_CHECK: Record<string, Entry> = {
  open: { label: 'Open', tone: 'warn' }, pass: { label: 'Passed', tone: 'ok' }, fail: { label: 'Failed', tone: 'danger' }, kept: { label: 'Still valid', tone: 'ok' },
};

const MAPS = { ex_unit: EX_UNIT, ex_step: EX_STEP, ex_revision: EX_REVISION, ws_definition: WS_DEFINITION, ws_order: WS_ORDER, ws_unit: WS_UNIT, ws_cost: WS_COST, sw_product: SW_PRODUCT, sw_work: SW_WORK, sw_release: SW_RELEASE, cu_customer: CU_CUSTOMER, cu_grant: CU_GRANT, cu_seat: CU_SEAT, cu_incident: CU_INCIDENT, ev_event: EV_EVENT, ev_booking: EV_BOOKING, bd_listing: BD_LISTING, bd_bid: BD_BID, bd_check: BD_CHECK, es_build: ES_BUILD, es_sale: ES_SALE, es_hold: ES_HOLD, es_payment: ES_PAYMENT, es_change: ES_CHANGE, sp_zone: SP_ZONE, sp_interface: SP_INTERFACE, sp_config: SP_CONFIG, sp_check: SP_CHECK,
  ro_release: RO_RELEASE, ro_check: RO_CHECK, ro_defect: RO_DEFECT, ro_load: RO_LOAD, ro_row: RO_ROW, ai_intake: AI_INTAKE, ai_job: AI_JOB, ai_field: AI_FIELD, ai_choice: AI_CHOICE, office: OFFICE, paper: PAPER, report_day: REPORT_DAY, report_fix: REPORT_FIX, result: RESULT, review: REVIEW, challenge: CHALLENGE, figure_row: FIGURE_ROW, task: TASK, project: PROJECT, approval: APPROVAL, gate: GATE, revision: REVISION, record: RECORD, report: REPORT_INPUT, log: LOG, renewal: RENEWAL, renewal_case: RENEWAL_CASE, renewal_source: RENEWAL_SOURCE, custody: CUSTODY,
  requirement: REQUIREMENT, design_input: DESIGN_INPUT, rfi: RFI, impact: IMPACT, submittal: SUBMITTAL, lot: LOT, life: LIFE, activity: ACTIVITY, progress_entry: PROGRESS_ENTRY, quality_point: QUALITY_POINT, inspection: INSPECTION, defect: DEFECT, position: POSITION, front: FRONT, handover: HANDOVER, handover_item: HANDOVER_ITEM,
  stock_status: STOCK_STATUS, stock_item: STOCK_ITEM, stock_record: STOCK_RECORD, stock_issue: STOCK_ISSUE, stock_transfer: STOCK_TRANSFER, stock_service: STOCK_SERVICE, stock_zone: STOCK_ZONE, stock_line: STOCK_LINE, stock_change: STOCK_CHANGE, stock_closing: STOCK_CLOSING, stock_value: STOCK_VALUE,
  buy_need: BUY_NEED, buy_round: BUY_ROUND, buy_tech: BUY_TECH, buy_order: BUY_ORDER, buy_shipment: BUY_SHIPMENT, buy_payment: BUY_PAYMENT, buy_check: BUY_CHECK, buy_case: BUY_CASE,
  com_contract: COM_CONTRACT, com_event: COM_EVENT, com_clock: COM_CLOCK, com_notice: COM_NOTICE, com_offer: COM_OFFER, com_cert: COM_CERT, com_check: COM_CHECK, com_person: COM_PERSON };

/** The words of a kind of state, in the order they are defined. */
export const stateOrder = (kind: keyof typeof MAPS): string[] => [...new Set(Object.values(MAPS[kind]).map((x) => x.label))];

export function stateLabel(kind: keyof typeof MAPS, state: string | null | undefined): Entry {
  if (!state) return { label: 'Not set', tone: 'neutral' };
  return MAPS[kind][state] ?? { label: state.replace(/_/g, ' '), tone: 'neutral' };
}

export const ROLE_NAMES: Record<string, string> = {
  EMP: 'Employee', MGT: 'Management', TEC: 'Technical authority', FIN: 'Financial authority', LEAD: 'Division or work lead',
  PM: 'Project owner', ENG: 'Technical contributor', REV: 'Independent reviewer', ACC: 'Accountant', BUY: 'Purchasing executor',
  PROC: 'External processor', STORE: 'Custodian', HOLD: 'Asset holder', DOC: 'Document controller', SIGN: 'Authorized signatory',
  IT: 'Platform operator', DEV: 'Software contributor', AUD: 'Read-only reviewer', BOT: 'Automation service',
};

/** "PM / REV" as the catalogue prints it, in words: "project owner / independent reviewer". */
export function roleText(codes: string | null | undefined): string {
  return (codes ?? '').replace(/\b[A-Z]{2,5}\b/g, (c) => (ROLE_NAMES[c] ? ROLE_NAMES[c].charAt(0).toLowerCase() + ROLE_NAMES[c].slice(1) : c)).replace(/^Direct$/, 'none needed').replace(/^Auto$/, 'automatic');
}

export const ENTRY_ROUTES: Record<string, string> = {
  potential: 'Potential project (opportunity or tender)',
  direct: 'External contract (signed agreement exists)',
  internal: 'Internal initiative',
};

export const BASIS_LABELS: Record<string, string> = {
  transaction: 'one-off override for this decision',
  project: 'project assignment',
  company_timed: 'time-limited company assignment',
  company: 'company default',
  cover: 'temporary cover',
};

export function subjectHref(type: string | null | undefined, id: string | null | undefined, hint?: string | null): string | null {
  if (!type || !id) return null;
  switch (type) {
    case 'task': return `/tasks/${id}`;
    case 'project': return hint === 'impact' ? `/projects/${id}/engineering?view=basis` : `/projects/${id}`;
    case 'engineering_impacts': return `/projects/${id}/engineering?view=basis`;
    case 'submittal': return `/engineering/submittals/${id}`;
    case 'lot': return `/engineering/lots/${id}`;
    case 'work_front': return `/engineering/fronts/${id}`;
    case 'inspection': return `/quality/inspections/${id}`;
    case 'defect': return `/quality/defects/${id}`;
    case 'requirement': case 'design_input': case 'rfi': case 'activity': case 'quality_point': case 'life_record': case 'handover_section':
      return `/engineering/open/${type}/${id}`;
    case 'document': return `/documents/${id}`;
    case 'approval': return `/approvals/${id}`;
    case 'form_record': return `/records/${id}`;
    case 'report': return `/reports/${id}`;
    case 'log': return `/reports/logs/${id}`;
    case 'report_paper': return `/reports/papers/${id}`;
    case 'report_correction': return `/reports/corrections/${id}`;
    case 'report_run': return '/reports/service';
    case 'review': return `/results/reviews/${id}`;
    case 'review_challenge': return `/results/challenges/${id}`;
    case 'review_standard': return '/results#standards';
    case 'process': return '/reports';
    case 'renewal': return `/renewals/${id}`;
    case 'renewal_case': return `/renewals/cases/${id}`;
    case 'custody': return `/custody#${id}`;
    case 'stock_item': return `/stock/items/${id}`;
    case 'stock_batch': return `/stock/units/${id}`;
    case 'stock_place': return `/stock/places/${id}`;
    case 'stock_supply': return `/stock/supplies/${id}`;
    case 'stock_demand': return `/stock/requests/${id}`;
    case 'stock_issue': return `/stock/issues/${id}`;
    case 'stock_transfer': return `/stock/transfers/${id}`;
    case 'stock_service': return `/stock/services/${id}`;
    case 'stock_case': return `/stock/cases/${id}`;
    case 'stock_count': return `/stock/counts/${id}`;
    case 'stock_adjustment': case 'stock_disposal': return `/stock/changes/${id}`;
    case 'stock_value': return '/stock?view=value';
    case 'buy_request': return `/purchasing/requests/${id}`;
    case 'buy_round': return `/purchasing/rounds/${id}`;
    case 'buy_order': return `/purchasing/orders/${id}`;
    case 'buy_shipment': return `/purchasing/shipments/${id}`;
    case 'buy_supplier': return `/purchasing/suppliers/${id}`;
    case 'buy_budget': return `/purchasing/budgets/${id}`;
    case 'buy_payment': return `/purchasing/payments/${id}`;
    case 'buy_case': return `/purchasing/cases/${id}`;
    case 'buy_extract': return `/purchasing/open/buy_offer/${id}`;
    case 'buy_need': case 'buy_instruction': case 'buy_offer': case 'buy_change': case 'buy_inspection': case 'buy_credit': case 'buy_charge': case 'buy_payee': case 'buy_advance': case 'buy_invoice': case 'buy_settlement':
      return `/purchasing/open/${type}/${id}`;
    case 'com_contract': return `/contracts/${id}`;
    case 'com_event': return `/contracts/events/${id}`;
    case 'com_clock': return `/contracts/deadlines/${id}`;
    case 'com_notice': return `/contracts/notices/${id}`;
    case 'com_variation': return `/contracts/variations/${id}`;
    case 'com_cert': return `/contracts/payments/${id}`;
    case 'com_claim': case 'com_offer': case 'com_reply': case 'com_concession': case 'com_measure': case 'com_value': case 'com_permit': case 'com_source': case 'com_amendment': case 'com_term': case 'com_receipt': case 'com_security': case 'com_settlement': case 'com_final':
      return `/contracts/open/${type}/${id}`;
    case 'routing_change': return '/admin/routing';
    case 'office_case': return `/office/cases/${id}`;
    case 'staff_paper': return `/office/papers/${id}`;
    case 'leave_type': case 'office_schedule': return '/office/setup';
    case 'ai_intake': return `/assist/files/${id}`;
    case 'ai_job': return `/assist/readings/${id}`;
    case 'ai_answer': return `/assist/answers/${id}`;
    case 'ex_unit': return `/growth/units/${id}`;
    case 'ws_order': return `/workshop/orders/${id}`;
    case 'ws_definition': return `/workshop/definitions/${id}`;
    case 'ws_question': return `/workshop/trace?question=${id}`;
    case 'ws_rate': return '/workshop?view=rates';
    case 'sw_product': return `/products/${id}`;
    case 'sw_release': return `/products/releases/${id}`;
    case 'cu_incident': return `/products/incidents/${id}`;
    case 'cu_customer': return `/products/customers/${id}`;
    case 'ev_organizer': return '/events?view=organizers';
    case 'ev_event': return `/events/${id}`;
    case 'bd_rule': case 'bd_account': return `/bidding?view=${type === 'bd_rule' ? 'rules' : 'accounts'}`;
    case 'bd_listing': return `/bidding/${id}`;
    case 'es_unit': return `/estate/${id}`;
    case 'sp_zone': return `/spaces/${id}`;
    case 'ex_record': case 'ws_alternative': case 'ws_cost': case 'cu_plan': case 'cu_entitlement': case 'es_hold': case 'es_change': return `/growth/open/${type}/${id}`;
    case 'ro_release': return `/rollout/${id}`;
    case 'ro_item': return `/rollout/tests/${id}`;
    case 'ro_defect': return `/rollout/problems/${id}`;
    case 'ro_load': return `/rollout/imports/${id}`;
    case 'ai_service': case 'ai_provider': return '/assist/service';
    case 'person': return '/admin/people';
    case 'policy': return '/admin/policies';
    case 'exception': return '/admin/exceptions';
    case 'blocker': return hint?.startsWith('task:') ? `/tasks/${hint.slice(5)}` : null;
    default: return null;
  }
}
