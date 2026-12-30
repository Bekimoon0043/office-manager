import type { Starter } from '@/components/action';

/**
 * The fourteen optional forms of Volume 17 with starting texts written for this platform.
 * The forms, their fields, who prepares and who decides come from the specification. The starting
 * texts are examples of good wording only: they set no limit, no price and no company rule, and what is
 * particular to a case stands in [brackets]. A form with words left in brackets cannot be sent.
 */
export type Kit = {
  id: string; title: string; purpose: string; maker: string; decider: string; rule: string; filing: string;
  open: { href: string; label: string; how: string };
  entries: Array<[label: string, hint: string, required?: boolean]>;
  sets: Array<{ key: string; title: string; starters: Starter[] }>;
};

const trial = (name: string, problem: string, cases: string, effort: string, gain: string, evidence: string, workflows: string, stop_rule: string): Starter => ({ name, values: { kind: 'trial', problem, cases, effort, gain, evidence, workflows, stop_rule } });
const FUNCTIONS: Record<string, Starter> = {
  EX01: trial('One repeat assembly', 'The same assembly is drawn and listed again for every job, and the workshop is not sure which list is current.', '[Assembly and job of the first case]\n[Assembly and job of the second case]', '[Hours] a week to prepare lists and answer questions', 'One approved list per assembly, and [hours] a week less preparation', 'The list used, the drawing revision and the corrections of every order', 'Drawings stay in Documents. Items stay in Stock. Checks stay in Quality.', 'Stop when an order starts from a list that is not approved.'),
  EX02: trial('One order with mixed lengths', 'Missing material and busy machines are found only when the work should start.', '[Order that waited for material]\n[Order that waited for a machine]', '[Hours] a week to look for material and move work', 'Missing material is known [days] before the start', 'Planned and real start of every order, and every shortage found', 'Project packages, stock requests and purchase requests keep their own approval.', 'Stop when a purchase is made twice, or when stock differs and nobody can explain it.'),
  EX03: trial('One order reconciled to zero', 'After a job nobody can say how much material went into the units and how much is left.', '[Job with a difference in material]', '[Hours] for each job to count and compare', 'Every issued quantity is explained before the order closes', 'The material balance of each order and the time it took', 'The stock ledger stays the only place that posts a movement.', 'Stop when material is missing and nobody can explain it.'),
  EX04: trial('Checks by serial number', 'Units leave the workshop without a result that can be found again.', '[Unit that came back from a site]', '[Hours] a week to look for test sheets', 'Every unit has one first result, its rework and its last result', 'First results, retests and units sent out', 'Quality decides on results. Stock decides what may be used.', 'Stop when a unit that was not accepted reaches a site.'),
  EX05: trial('Cost of one order', 'The cost of an order is put together by hand, and shared orders are split by feeling.', '[Order for two projects]', '[Hours] for every order', 'Finance can follow each amount to its source', 'The cost sheet, its sources and the questions Finance had', 'Finance decides on rates and on the split. No accounting entry is made here.', 'Stop when an internal issue is charged twice.'),
  EX06: trial('One release to a small group', 'Nobody can say which version runs where, and a failed installation is hard to undo.', '[Installation that failed]', '[Hours] a week for installations and questions', 'Every installation has a result and a tested way back', 'Installations planned, done, failed and waiting, and every recovery', 'A release needs the reviewer and the product lead. IT installs.', 'Stop when an installation cannot be undone or saved work does not open.'),
  EX07: trial('Two customer organizations', 'Seats, renewals and problems of customers are kept in messages.', '[Customer with a renewal that was missed]', '[Hours] a week to answer and to look things up', 'Every customer has one owner, a known end date and an answer in time', 'Seats used, renewals, answers in time and problems by release', 'Agreements stay in Contracts. Money stays with Finance.', 'Stop when a customer sees something of another customer.'),
  EX08: trial('One private test event', 'Places are promised by several people at once, and the entrance has no list it can trust.', '[Event with too many guests]', '[Hours] for each event', 'No place is given twice, and the entrance works from one list', 'Places offered, held, confirmed and used, and every exception', 'Payments stay with Finance. Attendees stay with the organizer.', 'Stop when more places are given than exist, or attendee details reach somebody outside.'),
  EX09: trial('One fictional lot', 'Offers arrive by message, and the order in which they came is disputed.', '[Sale with a disputed result]', '[Hours] for each sale', 'The result follows from published rules and can be shown again', 'Offers received, late offers, disputes and the time to a result', 'A purchase by Luxurycon keeps its own approval. So does a disposal.', 'Stop when a lot is awarded twice or an offer is seen before the end.'),
  EX10: trial('One building with a few units', 'Construction and sales keep two lists of the same units.', '[Unit promised to two families]', '[Hours] a week to compare the lists', 'One record per unit, with construction and reservation side by side', 'Reservations, conflicts found and units handed over', 'The project and its signed agreements stay the authority.', 'Stop when two reservations of one unit are confirmed.'),
  EX11: trial('One room with several teams', 'Teams finish their part, but nobody checks that the parts work together.', '[Room that needed a second visit]', '[Hours] for each room', 'Each handoff has a giver, a receiver and a result', 'Handoffs in time, checks repeated after a change and second visits', 'Each team keeps its own package. The shared milestone counts once.', 'Stop when a changed component stays in use without a new check.'),
  EX12: trial('One new workshop', 'A new place starts work before its people, tools and approvals are ready.', '[Place that opened too early]', '[Hours] to prepare a place', 'A place opens only after every setup step is checked', 'The setup steps, who did them and what was missing', 'Authority stays with management. Reports stay shared.', 'Stop when work is recorded in a place that is not open.'),
};

export const KITS: Kit[] = [
  {
    id: 'X01', title: 'Extension request', purpose: 'Ask management to switch on one optional function for a fixed group and time.', maker: 'Any employee', decider: 'Management, and Finance when money is needed', rule: 'Record the approved pilot boundary before activation.', filing: 'C14',
    open: { href: '/growth', label: 'Choose a function', how: 'Open the function, then "Ask for a trial".' },
    entries: [['Function', 'One function for each request', true], ['Business case', 'What goes wrong today, with real cases', true], ['Scope', 'People, places, products, first and last day', true], ['Pilot owner', 'Who answers for the trial, and an alternate', true], ['Benefit', 'What should get better, and how it is measured', true], ['Funding reference', 'Only when money is needed'], ['Stop rule', 'The event that ends the trial at once', true]],
    sets: Object.entries(FUNCTIONS).map(([code, s]) => ({ key: `propose.${code}`, title: `Request for ${code}`, starters: [s] })),
  },
  {
    id: 'X02', title: 'Product definition and material line', purpose: 'Say what the workshop makes: material, operations, tools and checks of one revision.', maker: 'Engineer', decider: 'Technical authority', rule: 'Reject cycles and unapproved alternatives.', filing: 'A22',
    open: { href: '/workshop?view=definitions', label: 'Open the definitions', how: 'Prepare a definition, then fill in its operations and checks.' },
    entries: [['Output revision', 'Item, variant and revision', true], ['Component', 'One line for each item', true], ['Quantity', 'For one finished unit', true], ['Unit', 'The unit of the store', true], ['Allowance', 'Approved extra material, in percent', true], ['Routing', 'The operations in their order', true], ['Inspection plan', 'Each check with its limits and its reviewer', true]],
    sets: [
      { key: 'operations', title: 'Operations', starters: [
        { name: 'Welded frame', values: { lines: [{ title: 'Cut to length', evidence: 'Cut list with the lot of each piece' }, { title: 'Fit and tack', evidence: 'Measured diagonals' }, { title: 'Weld', evidence: 'Name of the welder', hold_point: 'yes' }, { title: 'Clean and coat', evidence: 'Photo of the finished frame' }] } },
        { name: 'Pump and valve set', values: { lines: [{ title: 'Prepare pipes and fittings', evidence: 'Lot numbers' }, { title: 'Assemble', evidence: 'Marked torque points' }, { title: 'Pressure test', evidence: 'Gauge reading with time', hold_point: 'yes' }, { title: 'Label and pack', evidence: 'Serial number on the label' }] } },
        { name: 'Electrical panel', values: { lines: [{ title: 'Mount the parts', evidence: 'Photo of the open panel' }, { title: 'Wire and mark', evidence: 'Marked drawing' }, { title: 'Electrical test', evidence: 'Test sheet', hold_point: 'yes' }, { title: 'Close and label', evidence: 'Serial number on the label' }] } },
      ] },
      { key: 'checks', title: 'Checks', starters: [
        { name: 'Welded frame', values: { lines: [{ title: 'Size', method: 'Measure length, width and diagonals', unit: 'mm', rule: '[Largest permitted difference and its source]', sample: 'Every unit', failure: 'Hold the unit and tell the engineer' }, { title: 'Weld surface', method: 'Look at every weld', unit: '', rule: 'No crack, no hole, no open end', sample: 'Every unit', failure: 'Hold the unit for rework' }] } },
        { name: 'Pump and valve set', values: { lines: [{ title: 'Pressure', method: 'Calibrated gauge, closed valves', unit: 'bar', rule: '[Lowest and highest pressure and their source]', sample: 'Every unit', failure: 'Hold the unit and tell the engineer' }, { title: 'Leak', method: 'Look at every joint under pressure', unit: '', rule: 'No drop during the test time of the drawing', sample: 'Every unit', failure: 'Hold the unit for rework' }] } },
        { name: 'Electrical panel', values: { lines: [{ title: 'Insulation', method: 'Insulation tester', unit: 'MOhm', rule: '[Lowest value and its source]', sample: 'Every unit', failure: 'Hold the unit. Do not connect it.' }, { title: 'Function', method: 'Switch every circuit once', unit: '', rule: 'Every circuit does what the drawing says', sample: 'Every unit', failure: 'Hold the unit for rework' }] } },
      ] },
      { key: 'alternative', title: 'Substitute material', starters: [{ name: 'Same function, other maker', values: { evaluation: 'Compared with the approved item: [size, material, rating]. Difference: [difference]. Effect on the product: [effect].', restrictions: 'Only for [product or project]. Not for [excluded use].' } }] },
    ],
  },
  {
    id: 'X03', title: 'Production order', purpose: 'Order a quantity of one approved definition, with its destination and date.', maker: 'Planner', decider: 'Authorized lead', rule: 'No finished stock is created by order release.', filing: 'A41',
    open: { href: '/workshop', label: 'Open the workshop', how: 'Use "Plan an order".' },
    entries: [['Demand', 'The project package or the reason', true], ['Revision', 'The approved definition', true], ['Quantity and unit', 'Whole order, then each destination', true], ['Center', 'Workshop and cost center', true], ['Planned start', 'Material must be ready before it', true], ['Due', 'When the first destination needs it', true], ['Inspection', 'Comes from the definition', true]],
    sets: [{ key: 'order', title: 'Reason and route', starters: [
      { name: 'For a project', values: { origin: 'project', route: 'make', reason: '[Package] needs [quantity] by [date] for [activity on site].', route_reason: 'The workshop has the drawing, the tools and free time. Buying takes until [date].' } },
      { name: 'Refill the store', values: { origin: 'replenishment', route: 'make', reason: 'The free stock is below the reorder point. The last [months] used [quantity].', route_reason: 'Making a batch now fits between two project orders.' } },
      { name: 'Prototype', values: { origin: 'prototype', route: 'make', reason: 'We want to learn whether [question].', route_reason: 'Only our own workshop knows the design. The outputs are for tests, not for a site.' } },
      { name: 'Work given outside', values: { origin: 'project', route: 'subcontract', reason: '[Package] needs [quantity] by [date].', route_reason: 'We do not have [machine or skill]. [Workshop] made the same part for [earlier job].' } },
    ] }],
  },
  {
    id: 'X04', title: 'Material reconciliation', purpose: 'Explain what happened to every issued quantity.', maker: 'Custodian or holder', decider: 'Workshop reviewer', rule: 'Post through the stock ledger once.', filing: 'A36',
    open: { href: '/workshop', label: 'Choose an order', how: 'Open the order, then "Material".' },
    entries: [['Order', 'The production order', true], ['Lot', 'The lot that was issued', true], ['Issued', 'Quantity handed over', true], ['Used', 'Quantity inside the units', true], ['Returned', 'Unused pieces brought back', true], ['Recoverable', 'Offcuts that can be used again, each with its length', true], ['Loss', 'Scrap with a reason', true]],
    sets: [
      { key: 'use', title: 'Use and loss', starters: [{ name: 'Normal cutting loss', values: { note: 'Loss from saw cuts. The cut list is attached.' } }, { name: 'Damaged material', values: { note: 'Damaged during [operation]. The pieces are kept at [place] for the reviewer.' } }] },
      { key: 'difference', title: 'Quantity nobody can explain', starters: [{ name: 'Missing after a count', values: { note: 'Counted twice on [date] with [person]. Looked at [places]. The quantity was not found.' } }] },
    ],
  },
  {
    id: 'X05', title: 'Inspection and rework', purpose: 'Record the first result, the rework and the last result of each unit.', maker: 'Engineer', decider: 'Independent reviewer', rule: 'A retest cannot create another unit.', filing: 'A55',
    open: { href: '/workshop', label: 'Choose an order', how: 'Open the order, then "Units and checks".' },
    entries: [['Order', 'The production order', true], ['Serial number', 'As on the label', true], ['First result', 'Pass, hold or fail. It never changes', true], ['Rework', 'What was done, and by whom'], ['Retest', 'The new test record'], ['Last result', 'Pass, hold or fail', true]],
    sets: [
      { key: 'inspect', title: 'Result', starters: [{ name: 'Passed', values: { result: 'pass', note: 'All values are inside the limits. The test record is attached.' } }, { name: 'Hold', values: { result: 'hold', note: 'Found: [what was seen]. Place on the unit: [place]. Needed before a retest: [action].' } }, { name: 'Failed', values: { result: 'fail', note: 'Outside the limit: [check and value]. Likely cause: [cause]. The unit is marked and kept apart.' } }] },
      { key: 'settle', title: 'Decision on a held unit', starters: [{ name: 'Rework', values: { decision: 'rework', note: 'Repair: [steps]. Test again: [checks].' } }, { name: 'Scrap', values: { decision: 'scrap', note: 'The unit cannot be repaired because [reason]. Parts that can be kept: [parts].' } }] },
    ],
  },
  {
    id: 'X06', title: 'Lot trace', purpose: 'Follow a lot to every unit, and a unit back to its lots.', maker: 'Custodian', decider: 'Engineer', rule: 'Retain both forward and reverse tracing.', filing: 'A54',
    open: { href: '/workshop/trace', label: 'Trace a lot or a serial number', how: 'Enter a lot or a serial number. The trace is built from the records.' },
    entries: [['Input lot', 'As on the delivery', true], ['Certificate', 'The paper of the maker', true], ['Issue', 'The handover to the workshop', true], ['Order', 'The production order', true], ['Output serial number', 'Each unit that contains the lot', true], ['Destination', 'Where the unit went', true], ['Fitted location', 'Only after installation']],
    sets: [
      { key: 'question', title: 'Question a lot', starters: [{ name: 'Recall by the supplier', values: { reason: 'The supplier says on [date] that this lot has [fault]. The letter is attached.' } }, { name: 'Failure found by us', values: { reason: 'Unit [serial number] failed at [place]: [what happened]. The same lot is in other units.' } }] },
      { key: 'impact', title: 'Answer for one project', starters: [{ name: 'Checked, stays in use', values: { outcome: 'Checked [units] on [date]. No fault was found. They stay in use.' } }, { name: 'Taken out of use', values: { outcome: 'Took [units] out of use on [date]. Replacement: [plan].' } }] },
    ],
  },
  {
    id: 'X07', title: 'Production cost allocation', purpose: 'Show the cost of one order and its split over projects.', maker: 'Accountant', decider: 'Financial authority', rule: 'Do not charge an internal issue twice.', filing: 'C04',
    open: { href: '/workshop', label: 'Choose an order', how: 'Open the order, then "Cost". Working time and quantities are filled in from the records.' },
    entries: [['Order', 'The production order', true], ['Currency', 'One currency for each sheet', true], ['Material', 'Issued less returned', true], ['Labor', 'Confirmed time at the approved rate', true], ['Machine', 'Machine time at the approved rate', true], ['External', 'Work of other companies', true], ['Allocation', 'The share of each project and its basis', true]],
    sets: [{ key: 'rate', title: 'Basis of a rate', starters: [{ name: 'Labor', values: { kind: 'labor', basis: 'Payroll of [period] divided by paid working hours. The calculation is with Accounts under [reference].' } }, { name: 'Machine', values: { kind: 'machine', basis: 'Power, service and wear of [machine] in [period] divided by its running hours. The calculation is with Accounts under [reference].' } }] }],
  },
  {
    id: 'X08', title: 'Product release group', purpose: 'Bring one tested build to a named group, step by step.', maker: 'Developer', decider: 'Independent reviewer and product lead', rule: 'Use A10 against the approved artifact.', filing: 'C11',
    open: { href: '/products', label: 'Choose a product', how: 'Record a build, then "Prepare a release".' },
    entries: [['Product and build', 'The version and the mark of the file', true], ['Target group', 'Each installation by name', true], ['Planned, succeeded, failed, pending', 'Counted from the installations', true], ['Rollback', 'The earlier build and how to go back', true]],
    sets: [
      { key: 'build', title: 'Build', starters: [{ name: 'Desktop program', values: { environment: 'Windows [version], [memory], no internet needed', components: '[Library and version]', tests: '[Number] automatic checks. Opened and saved the sample of [earlier version].', limitations: 'Not tested with [case]. Known: [limitation].', rollback_note: 'Remove the program and install the earlier file. Saved work stays in the folder of the user.' } }, { name: 'Web service', values: { environment: 'Separate copy with the same settings as the live service', components: '[Library and version]', tests: '[Number] automatic checks and one manual run by [person].', limitations: 'Not tested with more than [number] users at once.', rollback_note: 'Start the earlier version again. The database change can be undone with [step].' } }] },
      { key: 'release', title: 'Release', starters: [{ name: 'First small group', values: { audience: 'The offices named below. Each has a contact who was told.', changes: 'New: [change]. Corrected: [fault]. Nothing else changes for the user.', test_data: 'The sample project [name]. It contains no customer data.' } }, { name: 'Urgent correction', values: { audience: 'Every installation with version [version]', changes: 'Corrects [incident]. No other change.', test_data: 'The file with which the fault was shown, without customer data.' } }] },
      { key: 'recover', title: 'Recovery', starters: [{ name: 'Earlier version restored', values: { note: 'Installed the earlier version, opened [file], changed one value, saved and opened it again.' } }] },
    ],
  },
  {
    id: 'X09', title: 'Customer entitlement', purpose: 'Give a checked customer a number of seats for a fixed time.', maker: 'Product owner', decider: 'Authorized lead', rule: 'No duplicate seat assignment. Keep credentials outside this register.', filing: 'C10',
    open: { href: '/products?view=customers', label: 'Choose a customer', how: 'Open the customer, then "Ask for seats".' },
    entries: [['Customer', 'A checked organization', true], ['Product and plan', 'An approved plan revision', true], ['Seats', 'Whole seats', true], ['Active and requested', 'Counted from the seats in use', true], ['Start and end', 'Inside the agreement', true]],
    sets: [
      { key: 'plan', title: 'Plan', starters: [{ name: 'Subscription for a team', values: { basis: 'subscription', upgrade: 'A customer can add seats at any time. The price counts from that day.', cancellation: 'The agreement ends on its last day. Seats then stop after the days of grace.', support: 'Questions by [channel] on working days. First answer within [time].' } }, { name: 'Paid once', values: { basis: 'one_time', upgrade: 'A later version needs a new agreement.', cancellation: 'The customer keeps the version that was paid for.', support: 'Corrections of this version until [date].' } }] },
      { key: 'renew', title: 'Renewal', starters: [{ name: 'Offer the same terms', values: { proposal: 'Same plan and [number] seats for another [period]. Contact: [person]. Answer needed by [date].' } }] },
    ],
  },
  {
    id: 'X10', title: 'Product incident', purpose: 'Handle one fault once, and answer each customer apart.', maker: 'Support lead', decider: 'Product owner', rule: 'Keep customer information separated.', filing: 'C09',
    open: { href: '/products', label: 'Choose a product', how: 'Open the product, then "Report an incident".' },
    entries: [['Product and release', 'Where it happens', true], ['Organization', 'One case for each customer', true], ['Impact', 'What the user cannot do', true], ['Started', 'When it was first seen', true], ['Workaround', 'What the user can do now', true], ['Resolution', 'What was corrected']],
    sets: [
      { key: 'incident', title: 'Incident', starters: [{ name: 'Saved work does not open', values: { title: 'Saved work does not open', impact: 'The user cannot continue earlier work.', workaround: 'Stop using the new version. Keep the file unchanged. Open it with the earlier version.', major: true } }, { name: 'Wrong output', values: { title: 'Wrong value in [output]', impact: 'A printed or exported value is wrong when [condition].', workaround: 'Check [value] by hand until the correction is installed.' } }, { name: 'Slow or stops', values: { title: '[Function] is slow or stops', impact: 'The user waits or starts again. No work is lost.', workaround: 'Save often and close other files.' } }] },
      { key: 'report', title: 'Case of one customer', starters: [{ name: 'First call', values: { channel: 'Phone', summary: 'They were doing [step] when [what happened]. It affects [number] people. They need it by [time].' } }] },
      { key: 'answer', title: 'Answer', starters: [{ name: 'We are working on it', values: { body: 'We can show the fault here. Please use [workaround]. We answer again on [time].' } }, { name: 'Corrected, please check', values: { body: 'The correction is in version [version]. Please open [file] and tell us whether it works.' } }] },
    ],
  },
  {
    id: 'X11', title: 'Event capacity exception', purpose: 'Decide what happens when more places are asked for than a session has.', maker: 'Organizer', decider: 'Product owner', rule: 'Prevent competing allocations above capacity.', filing: 'C10',
    open: { href: '/events', label: 'Choose an event', how: 'Open the event, then "Ask for more places".' },
    entries: [['Event and session', 'One session for each request', true], ['Capacity', 'What the place safely allows', true], ['Confirmed', 'Counted from the bookings', true], ['Active holds', 'Counted from the bookings', true], ['Requested', 'Places that are asked for', true], ['Resolution', 'What was decided, and why', true]],
    sets: [
      { key: 'event', title: 'Rules of an event', starters: [{ name: 'Free visit', values: { criteria: 'Everybody with a confirmed booking. Children come with an adult.', cancellation: 'A booking can be cancelled until the session starts. The place is then free for others.', reentry: 'allowed' } }, { name: 'Ticketed evening', values: { criteria: 'Everybody with a confirmed ticket. One person for each ticket.', cancellation: '[When a ticket can be returned, and what is paid back]', reentry: 'not_allowed', paid: true } }] },
      { key: 'exception', title: 'Request', starters: [{ name: 'Second session', values: { proposal: 'Offer a second session on [time] in the same place, instead of more people at once.' } }, { name: 'Larger room', values: { proposal: 'Move the session to [room]. Its safe capacity is [number], shown in [paper].' } }] },
    ],
  },
  {
    id: 'X12', title: 'Bid outcome review', purpose: 'Review the result of a lot against the rules that were published.', maker: 'Operator', decider: 'Independent reviewer', rule: 'No internal purchase without the independent F01 route.', filing: 'C10',
    open: { href: '/bidding', label: 'Choose a lot', how: 'Open a closed lot. The result and its basis are filled in.' },
    entries: [['Lot', 'The published lot', true], ['Rule revision', 'The rules in force at the opening', true], ['Cutoff', 'The closing time', true], ['Eligible offers', 'Taken when the lot closed', true], ['Proposed result', 'Follows from the rules', true], ['Tie rule', 'Used only for equal offers', true], ['Dispute', 'Must be settled first']],
    sets: [
      { key: 'rules', title: 'Bidding rules', starters: [{ name: 'Sale to the highest offer', values: { direction: 'highest', tie_rule: 'earliest', second_rule: 'receipt', withdrawal: 'until_close', fees: 'None', disputes: 'In writing to the reviewer within [days]. The result waits until the answer.' } }, { name: 'Service for the lowest offer', values: { direction: 'lowest', tie_rule: 'review', second_rule: 'review', withdrawal: 'until_close', fees: 'None', disputes: 'In writing to the reviewer within [days]. The result waits until the answer.' } }] },
      { key: 'listing', title: 'Lot', starters: [{ name: 'Used equipment', values: { condition: 'Used. Works when tested on [date].', uncertain: 'Running hours and earlier repairs are not known.', inspection: 'By appointment at [place] until [date].', eligibility: 'Checked accounts only' } }] },
      { key: 'award', title: 'Outcome', starters: [{ name: 'Confirm', values: { outcome: 'confirm', note: 'Compared the offers with the published rules. The result follows from them. No dispute is open.' } }, { name: 'No award', values: { outcome: 'none', note: 'No award because [reason]. Everybody who made an offer is told.' } }] },
    ],
  },
  {
    id: 'X13', title: 'Unit reservation', purpose: 'Hold one unit for one purchaser until a fixed time.', maker: 'Civil lead', decider: 'Authorized manager', rule: 'Only one overlapping exclusive hold is permitted.', filing: 'C14',
    open: { href: '/estate', label: 'Choose a unit', how: 'Open the unit, then "Ask for a reservation".' },
    entries: [['Unit', 'Its permanent number', true], ['Hold', 'Given when it is recorded', true], ['Start and end', 'An exact time', true], ['Status', 'Held, released, expired or allocated', true], ['Agreement', 'Only when it is signed']],
    sets: [
      { key: 'hold', title: 'Terms', starters: [{ name: 'Time to decide', values: { terms: 'The unit is kept until the end shown. Without a signed agreement by then it is free again. Nothing is owed.' } }, { name: 'With a deposit', values: { terms: 'The unit is kept until the end shown against a deposit of [amount]. [What happens to the deposit when no agreement is signed]' } }] },
      { key: 'change', title: 'Change for a purchaser', starters: [{ name: 'Move an inside wall', values: { request: 'Move the wall between [room] and [room] by [distance].', services: 'Lights, sockets and air outlets of both rooms. Check whether the wall carries load.' } }] },
      { key: 'handover', title: 'Handover', starters: [{ name: 'Residence', values: { defects: 'None open. Or: [defect, who corrects it, date]', keys: '[Number] keys for the unit, [number] for the building', equipment: '[Equipment with serial number]', manuals: 'Handed over on paper: [list]' } }] },
    ],
  },
  {
    id: 'X14', title: 'Smart Spaces configuration', purpose: 'Record what is installed in one place, and which checks a change opens again.', maker: 'Project owner', decider: 'Independent reviewer', rule: 'Reopen affected checks after a component change.', filing: 'A58',
    open: { href: '/spaces', label: 'Choose a zone', how: 'Open the zone, then "Record an installation".' },
    entries: [['Zone', 'Room or area', true], ['Equipment', 'Model and serial number', true], ['Drawing revision', 'The one that was built', true], ['Software build', 'Version in use', true], ['Interface', 'The handoffs between teams', true], ['Verification', 'Each check with its result', true], ['Affected teams', 'Who must check again', true]],
    sets: [
      { key: 'interface', title: 'Handoff', starters: [{ name: 'Power', values: { title: 'Power for [equipment]', required: 'Tested supply at [place] with [rating], marked and switched off. Test sheet attached.' } }, { name: 'Data', values: { title: 'Data line for [equipment]', required: 'Tested line at [place], marked at both ends. Measurement attached.' } }, { name: 'Base and fixing', values: { title: 'Base for [equipment]', required: 'Finished base at the size and level of the drawing. Measured by [person].' } }] },
      { key: 'config', title: 'Installation', starters: [{ name: 'Screen and player', values: { checks: [{ title: 'Picture', basis: 'equipment' }, { title: 'Content plays as planned', basis: 'software' }, { title: 'Brightness and time plan', basis: 'setting' }] } }, { name: 'Fountain control', values: { checks: [{ title: 'Emergency stop', basis: 'all' }, { title: 'Pump and light sequence', basis: 'software' }, { title: 'Water level limits', basis: 'setting' }, { title: 'Wiring against the drawing', basis: 'drawing' }] } }] },
    ],
  },
];

const SETS = new Map(KITS.flatMap((k) => k.sets.map((s) => [s.key, s.starters] as const)));
/** The starting texts of one form, for the dialog that sends it. */
export const starters = (key: string): Starter[] => SETS.get(key) ?? [];
export const kitOf = (id: string) => KITS.find((k) => k.id === id);
