// Sample records of the optional functions (Volume 17) for the local stand-in: eleven functions in
// a trial and one waiting for its decision, with work in different states on every screen.
import * as flows from '../helpers/flows.mjs';

const soon = (minutes) => new Date(Date.now() + minutes * 60000).toISOString();
const H = 60, D = 24 * H;

export async function growth(db, { id, day, step, project }) {
  const as = (k, op, p) => db.as(k).ok(op, p), decide = (request, ...who) => db.decideAll(request, ...who);
  const paper = async (who, title, project_id = null, cls = project_id ? 'FILE.A36' : 'FILE.C06') => (await db.addDocument(who, { title, class_code: cls, project_id })).document_id;
  const request = (type, x) => db.val(`select id from public.approval_requests where subject_type = $1 and subject_id = $2 and state = 'open' limit 1`, [type, x]);
  const [p, pkg] = [project.id, project.packages[0]];
  await db.grantRole('doc', { role: 'DOC', scope_type: 'project', project_id: p }); // plans the production for this project
  const ctx = {};

  const store = await db.val(`select id from public.stock_locations where name = 'Sample main store'`);
  const spot = async (name, kind, project_id = null) => (await as('burook', 'stock.place', { name, kind, project_id, custodian_id: id('keep'), backup_id: id('keep2'), address: 'Sample address' })).location_id;
  const shopStore = await spot('Sample workshop store', 'store'), site = await spot('Sample fountain site store', 'site', p);

  const everybody = ['burook', 'samuel', 'lead', 'pm', 'eng', 'rev', 'keep', 'keep2', 'acc', 'emp', 'doc', 'ops', 'dev', 'proc'].map(id);
  const propose = async (code, problem, o = {}) => (await as('lead', 'growth.propose', { code, kind: 'trial', problem, cases: ['Sample case of last month'], effort: 'Four hours a week', gain: 'Two hours less each week', cost_owner_id: id('samuel'), evidence: 'Sample notes of four weeks', workflows: 'Stock, tasks and approvals', stop_rule: 'Stop at the first difference nobody can explain', pilot_owner_id: id('lead'), alternate_id: id('pm'), people: everybody, location_ids: [shopStore, store, site], products: [], starts_on: await day(0), ends_on: await day(60), ...o })).record_id;
  const WHY = { EX01: 'Finished parts are not visible until they reach a site', EX02: 'Drawings of earlier revisions are still used at the bench', EX03: 'Nobody sees when a bench is full', EX04: 'Test results are kept on loose paper', EX05: 'The cost of one panel is a guess', EX06: 'Two offices install different builds', EX07: 'End dates of agreements are missed', EX08: 'Visitors are counted by hand', EX09: 'Used equipment is sold by phone calls', EX10: 'Two people promised the same apartment', EX11: 'Teams wait for each other in equipped rooms' };
  for (const [code, why] of Object.entries(WHY)) await step(`function ${code}`, async () => {
    const record = await propose(code, why); await decide(await request('ex_record', record), 'burook', 'samuel');
    const release = await db.val(`insert into public.ro_releases (ref, title, scope, build, coordinator_id, backup_id, state, created_by) values ($1, 'Sample function release', $2, 'sample build', $3, $4, 'live', $3) returning id`, [`LC-REL-S${code.slice(2)}`, why, id('burook'), id('samuel')]);
    await as('burook', 'growth.activate', { record_id: record, release_id: release });
    if (code === 'EX01') for (const [basis, from, to, cases, handling_minutes] of [['before', -30, -16, 20, 900], ['trial', 0, 0, 8, 200]]) await as('lead', 'growth.measure', { record_id: record, basis, from_on: await day(from), to_on: await day(to), cases, handling_minutes, checking_minutes: 40, corrections: 2, unresolved: 1, support_minutes: 30 });
  });
  await step('function waiting for a decision', () => propose('EX12', 'A second workshop would need its own numbers'));

  const openUnit = async (o) => {
    const u = await as('burook', 'growth.unit', { lead_id: id('lead'), alternate_id: id('pm'), purpose: 'Sample workshop trial', ...o });
    for (const s of await db.q('select * from public.ex_steps where unit_id = $1', [u.unit_id])) {
      const who = s.by_finance ? 'acc' : 'eng';
      await as('lead', 'growth.assign', { step_id: s.id, owner_id: id(who), due_on: await day(3) });
      await as(who, 'growth.step', { step_id: s.id, note: 'Arranged and shown to the lead', document_id: await paper(who, 'Setup record') });
      await as(s.by_finance ? 'samuel' : 'lead', 'growth.check', { step_id: s.id, outcome: 'accept' });
    }
    await as('burook', 'growth.open', { unit_id: u.unit_id }); return u.unit_id;
  };
  await step('workshop', async () => {
    ctx.shop = await openUnit({ kind: 'location', name: 'Sample workshop', location_id: shopStore });
    ctx.bench = await openUnit({ kind: 'work_center', name: 'Assembly bench', parent_id: ctx.shop, capability: 'assembly', shift_starts: '08:00', shift_minutes: 480 });
    ctx.cost = await openUnit({ kind: 'cost_center', name: 'Workshop cost', finance_map: 'Account 5100' });
    await as('burook', 'growth.unit', { kind: 'work_center', name: 'Welding bay', parent_id: ctx.shop, capability: 'welding', shift_starts: '08:00', shift_minutes: 480, lead_id: id('lead'), alternate_id: id('pm'), purpose: 'Frames of our own' });
  });

  await step('production', async () => {
    const item = async (name, o = {}) => { const r = await as('keep', 'item.save', { name, category: 'component', tracking: 'quantity', unit: 'piece', model: `${name} S1`, specification: 'As in the data sheet', technical: true, aliases: [], parts: [], ...o }); const s = await as('keep', 'item.submit', { item_id: r.item_id, difference: 'A different sample article' }); await decide(s.request_id, 'rev'); return r.item_id; };
    const stocked = async (item_id, quantity, lot_no) => { const s = await as('keep', 'supply.save', { item_id, quantity, supplier: 'Sample supplier', order_reference: 'Sample order 9', buyer_id: id('pm'), location_id: store, expected_on: await day(1) }); const r = await as('keep', 'supply.receive', { supply_id: s.supply_id, quantity, serials: [], lot_no, document_id: await paper('keep', 'Delivery note') }); await as('eng', 'stock.assess', { batch_id: r.batch_ids[0], location_id: store, accepted: quantity, held: 0, rejected: 0, document_id: await paper('eng', 'Inspection record') }); return r.batch_ids[0]; };
    const elbow = await item('Elbow fitting'), bracket = await item('Mounting bracket'), panel = await item('Pump panel', { tracking: 'serial', category: 'equipment' }), frame = await item('Lamp frame', { tracking: 'serial', category: 'equipment' });
    const elbows = await stocked(elbow, 30, 'EL-4'), brackets = await stocked(bracket, 12, 'BR-2');
    const check = [{ title: 'Pressure', method: 'Gauge, ten minutes', unit: 'bar', rule: '4 to 6 bar without a drop', low: '4', high: '6', sample: 'Every unit', reviewer_id: id('rev'), failure: 'Hold it and tell the engineer' }];
    const define = async (item_id, rev, materials, go = true, operations = [{ title: 'Assemble', center_id: ctx.bench, setup_minutes: '30', run_minutes: '30' }, { title: 'Wire and label', center_id: ctx.bench, setup_minutes: '10', run_minutes: '20', after_seq: '1' }]) => {
      const d = (await as('eng', 'workshop.definition', { item_id, revision: rev, drawing_id: await paper('eng', 'Workshop drawing'), effective_from: await day(0), owner_id: id('eng') })).definition_id;
      await as('eng', 'workshop.materials', { definition_id: d, lines: materials }); await as('eng', 'workshop.operations', { definition_id: d, lines: operations }); await as('eng', 'workshop.checks', { definition_id: d, lines: check });
      if (go) { await as('eng', 'workshop.definition_submit', { definition_id: d }); if (go !== 'wait') await decide(await request('ws_definition', d), 'burook', 'samuel'); } return d;
    };
    const A = await define(panel, 'A', [{ item_id: elbow, quantity: '4', unit: 'piece' }]), F = await define(frame, 'A', [{ item_id: bracket, quantity: '2', unit: 'piece', allowance: '0.5' }], true, [{ title: 'Assemble', center_id: ctx.bench, setup_minutes: '10', run_minutes: '15' }]);
    await define(frame, 'B', [{ item_id: bracket, quantity: '3', unit: 'piece' }], false);
    const plan = async (definition_id, quantity, o = {}, go = 'release') => {
      const r = (await as('doc', 'workshop.order', { origin: 'project', definition_id, quantity, workshop_id: ctx.shop, cost_center_id: ctx.cost, engineer_id: id('eng'), reason: 'Needed for the pump room', route: 'make', route_reason: 'The bench is free', may_split: true, starts_on: await day(0), due_on: await day(12), lines: [{ project_id: p, package_id: pkg, quantity: String(quantity), destination_id: site, needed_on: await day(14) }], ...o })).order_id;
      if (!go) return r; const s = await as('doc', 'workshop.submit', { order_id: r }); if (go === 'wait') return r;
      await decide(s.request_id, 'burook', 'samuel', 'pm'); await as('lead', 'workshop.release', { order_id: r, operator_id: id('emp') }); return r;
    };
    const units = (o) => db.q('select * from public.ws_units where order_id = $1 order by no', [o]), steps = (o) => db.q('select * from public.ws_steps where order_id = $1 order by seq', [o]);
    let back = 6 * D;
    const run = async (step_id, unit_ids, minutes, o = {}) => { back -= minutes + 5; return as('emp', 'workshop.run', { step_id, unit_ids, started_at: soon(-back - minutes), stopped_at: soon(-back), note: 'Done as drawn', ...o }); };
    const inspect = async (unit_id, result, value, o = {}) => as('rev', 'workshop.inspect', { unit_id, result, values: (await db.q('select c.id from public.ws_checks c join public.ws_parts t on t.definition_id = c.definition_id join public.ws_units u on u.part_id = t.id where u.id = $1', [unit_id])).map((c) => ({ check_id: c.id, value })), document_id: await paper('rev', 'Pressure test record'), ...o });
    const draw = async (o, batch_id, quantity) => { const demand_id = await db.val('select demand_id from public.ws_needs where order_id = $1', [o]); const r = await as('keep', 'demand.reserve', { demand_id, location_id: store, quantity, batch_id }); const k = await as('keep', 'issue.send', { location_id: store, batch_id, quantity, purpose: 'consumption', holder_id: id('emp'), reservation_id: r.reservation_id }); await as('emp', 'issue.receive', { issue_id: k.issue_id, quantity }); return k.issue_id; };
    const settle = async (order_id) => { for (const c of await db.q(`select distinct on (c.id) c.*, u.kind as use_kind from public.stock_closings c join public.ws_uses u on u.closing_id = c.id where u.order_id = $1`, [order_id])) if (['offcut', 'uncut'].includes(c.use_kind)) await as('keep', 'issue.accept', { closing_id: c.id, good: c.quantity, poor: 0, missing_parts: [] }); else await as('rev', 'issue.confirm', { closing_id: c.id, outcome: 'accept' }); };

    // a batch in work: one unit passed, one on hold, one to be inspected, the rest at the bench
    const one = await plan(A, 6), u1 = (await units(one)).map((x) => x.id), s1 = await steps(one), i1 = await draw(one, elbows, 24);
    await run(s1[0].id, u1.slice(0, 5), 150); await run(s1[1].id, u1.slice(0, 3), 70);
    await as('emp', 'workshop.finish', { order_id: one, lines: u1.slice(0, 3).map((unit_id, i) => ({ unit_id, serial: `PP-${101 + i}` })) });
    await inspect(u1[0], 'pass', '5'); await inspect(u1[1], 'hold', '3.2', { note: 'The pressure drops after four minutes', owner_id: id('eng'), review_on: await day(2) });
    await as('emp', 'workshop.use', { issue_id: i1, unit_ids: u1.slice(0, 3), used: 12, note: 'Fitted as drawn' });

    // a finished batch, sent to the site, with its balance and first cost sheet; later its material is questioned
    const two = await plan(F, 4, { reason: 'Lamps around the basin' }), u2 = (await units(two)).map((x) => x.id), i2 = await draw(two, brackets, 10);
    await run((await steps(two))[0].id, u2, 70); await as('emp', 'workshop.finish', { order_id: two, lines: u2.map((unit_id, i) => ({ unit_id, serial: `LF-${201 + i}` })) }); for (const x of u2) await inspect(x, 'pass', '5');
    await as('emp', 'workshop.use', { issue_id: i2, unit_ids: u2, used: 8, uncut: 1, loss: 1, note: 'One bracket bent' }); await settle(two); await as('rev', 'workshop.sign', { order_id: two });
    await as('lead', 'workshop.time', { order_id: two, outcome: 'accept', run_ids: (await db.q('select id from public.ws_runs where order_id = $1', [two])).map((r) => r.id) });
    await as('keep', 'workshop.dispatch', { order_id: two, line_id: await db.val('select id from public.ws_lines where order_id = $1', [two]), unit_ids: u2.slice(0, 2), expected_on: await day(2), contact: 'Sample driver' });
    await step('workshop cost', async () => {
      const rate = (await as('acc', 'workshop.rate', { kind: 'labor', amount: 180, currency: 'ETB', starts_on: await day(-30), basis: 'Sample payroll of last month divided by the hours worked' })).rate_id; await decide(await request('ws_rate', rate), 'samuel', 'burook');
      await as('acc', 'workshop.rate', { kind: 'machine', center_id: ctx.bench, amount: 90, currency: 'ETB', starts_on: await day(0), basis: 'Sample price of the bench over five years' });
      await as('acc', 'workshop.cost', { order_id: two, currency: 'ETB', issued: [{ issue_id: i2, amount: '1500' }], returned: [], outside: [], shares: [] });
    });
    await step('questioned lot', async () => as('rev', 'workshop.question', { batch_id: brackets, reason: 'The supplier says that part of this lot is too soft' }));

    // missing material and a changed drawing; one order with management, one still a draft
    const three = await plan(A, 10, { reason: 'Second pump room', due_on: await day(1) });
    await as('eng', 'workshop.change', { order_id: three, definition_id: await define(panel, 'B', [{ item_id: elbow, quantity: '5', unit: 'piece' }]), reason: 'A drain is added', effects: 'One more fitting for each panel, ten more minutes' });
    await plan(A, 2, { reason: 'Spare panels' }, 'wait'); await plan(F, 3, { reason: 'Lamps for the entrance' }, false);
  });

  await step('software', async () => {
    const product = (await as('lead', 'software.product', { name: 'Sample layout program', purpose: 'Fountain layouts for our own offices and clients', lead_id: id('lead'), support_id: id('emp'), alternate_id: id('pm'), data_classes: 'Project drawings', environments: 'Windows 11', components: ['Layout', 'Hydraulics', 'Printing'] })).product_id;
    for (const stage of ['discovery', 'prototype', 'trial']) await as('burook', 'software.stage', { product_id: product, stage, reason: 'Sample decision after a review' });
    await as('lead', 'software.work', { product_id: product, kind: 'item', title: 'Print on A1', problem: 'The program prints A3 only', outcome: 'One sheet for the site', priority: 'high', developer_id: id('dev'), reviewer_id: id('rev'), effort: 'Three days' });
    await as('dev', 'software.work', { product_id: product, kind: 'initiative', title: 'Work without a connection', problem: 'Sites have no signal', outcome: 'A layout opens on site', demand: 'Asked by two sites', effort: 'Six weeks', budget_owner_id: id('burook'), starts_on: await day(10), target_on: await day(60), acceptance: 'A layout is changed on site and kept', agreement_ref: 'Sample agreement 7' });
    const sha = (c) => c.repeat(64), points = { install: 'pass', sample: 'pass', saved: 'pass', output: 'pass', licence: 'pass', recovery: 'pass' };
    const build = async (version, artifact, o = {}) => (await as('dev', 'software.build', { product_id: product, version, source_revision: `rev-${version}`, artifact, environment: 'Windows 11', components: 'Reader 4', tests: '120 checks passed', limitations: 'No Mac version', rollback_note: 'Install the earlier file', ...o })).build_id;
    const release = async (build_id, targets, o = {}) => (await as('dev', 'software.release', { build_id, audience: 'Our own offices first', changes: 'Faster layout and new pipe sizes', test_data: 'Sample project', window_from: soon(-H), window_to: soon(3 * D), observe_until: soon(6 * D), operator_id: id('ops'), reviewer_id: id('rev'), targets, ...o })).release_id;
    const approve = async (release_id, artifact) => { await as('rev', 'software.verify', { release_id, artifact, ...points, note: 'All six points passed on a clean computer', document_id: await paper('rev', 'Build test record') }); await decide((await as('dev', 'software.submit', { release_id })).request_id ?? await request('sw_release', release_id), 'rev', 'lead'); };
    const targets = (r) => db.q('select * from public.sw_targets where release_id = $1 order by group_no, name', [r]), put = (t, outcome, version, artifact, o = {}) => as('ops', 'software.deploy', { target_id: t.id, outcome, version, report: 'Opened the sample project', artifact, ...o });
    const b1 = await build('1.0.0', sha('a')), r1 = await release(b1, [{ name: 'Main office', group_no: '1' }]); await approve(r1, sha('a')); await put((await targets(r1))[0], 'succeeded', '1.0.0', sha('a')); await as('lead', 'software.group', { release_id: r1, decision: 'close', reason: 'Used for a week without a problem' });
    const b2 = await build('1.1.0', sha('b'), { rollback_id: b1 }), r2 = await release(b2, [{ name: 'Main office', group_no: '1' }, { name: 'Site office', group_no: '1' }, { name: 'Workshop', group_no: '1' }, { name: 'Client office', group_no: '2' }]); await approve(r2, sha('b'));
    const t = await targets(r2); await put(t[0], 'succeeded', '1.1.0', sha('b')); await put(t[1], 'failed', null, sha('b'), { report: 'Yesterday\'s layout does not open', blocks_reopening: true });
    await release(await build('1.2.0', sha('c'), { rollback_id: b2 }), [{ name: 'Main office', group_no: '1' }]);

    const plan = (await as('emp', 'customer.plan', { product_id: product, name: 'Team', basis: 'subscription', price: 1200, currency: 'ETB', grace_days: 5, upgrade: 'At any time', cancellation: 'At the end of the period', support: 'Working days, 8:00 to 17:00', effective_from: await day(-1) })).plan_id; await decide(await request('cu_plan', plan), 'burook', 'samuel', 'lead', 'pm');
    const customer = async (who, name, ends, check = true) => { const c = (await as(who, 'customer.save', { name, agreement_ref: `SAMPLE-AG-${name.length}`, contacts: [{ name: 'Sample office manager', role: 'Buyer', route: 'Phone' }], owner_id: id(who), assigned: [id('acc')], starts_on: await day(-1), ends_on: await day(ends) })).customer_id; if (check) await as('burook', 'customer.verify', { customer_id: c, note: 'Register entry and agreement seen' }); return c; };
    const c1 = await customer('emp', 'Sample design office', 200), c2 = await customer('proc', 'Sample water school', 25); await customer('emp', 'Sample garden company', 300, false);
    const e = (await as('emp', 'customer.entitle', { customer_id: c1, plan_id: plan, seats: 5, starts_on: await day(0), ends_on: await day(20) })).entitlement_id; await decide(await request('cu_entitlement', e), 'burook', 'samuel', 'lead', 'pm');
    for (const holder of ['Drawing desk 1', 'Drawing desk 2', 'Drawing desk 3']) await as('emp', 'customer.seat', { entitlement_id: e, holder });
    await as('emp', 'customer.renew', { entitlement_id: e, proposal: 'Same plan, five seats for one more year' });
    await as('proc', 'customer.entitle', { customer_id: c2, plan_id: plan, seats: 10, starts_on: await day(0), ends_on: await day(20) });
    const i = (await as('emp', 'customer.incident', { product_id: product, release_id: r2, version: '1.1.0', title: 'Saved layouts do not open', impact: 'One office cannot open the work of yesterday', major: true, started_at: soon(-3 * H), workaround: 'Use version 1.0.0', owner_id: id('dev') })).incident_id;
    await as('emp', 'customer.report', { incident_id: i, customer_id: c1, reporter: 'Sample office manager', channel: 'Phone', summary: 'They cannot open the layout of yesterday', next_response_at: soon(2 * H) });
    await as('acc', 'customer.bill', { customer_id: c1, entitlement_id: e, invoice_ref: 'SAMPLE-INV-1', period: 'First year', quantity: 5, currency: 'ETB', amount: 6000, due_on: await day(10), due_basis: 'Agreement, clause 4' });
  });

  await step('events', async () => {
    const o = (await as('lead', 'booking.organizer', { name: 'Sample water day team', contact: 'Front desk', support_id: id('lead'), operators: [id('emp'), id('pm')] })).organizer_id; await as('burook', 'booking.organizer', { organizer_id: o, step: 'verify', note: 'Our own team' });
    await as('lead', 'booking.organizer', { name: 'Sample garden club', contact: 'Office of the club', support_id: id('pm'), operators: [id('eng')] });
    const plan = async (title, sessions, x = {}, go = true) => { const e = (await as('emp', 'booking.event', { organizer_id: o, title, place: 'Sample hall', time_zone: 'Africa/Addis_Ababa', opens_at: soon(-D), closes_at: soon(5 * D), criteria: 'Everybody with a confirmed booking', cancellation: 'Until the day before', reentry: 'not_allowed', hold_minutes: 30, sessions, ...x })).event_id; if (go) await as('emp', 'booking.publish', { event_id: e }); return e; };
    const e = await plan('Water day', [{ name: 'Morning', starts_at: soon(6 * D), ends_at: soon(6 * D + 3 * H), capacity: '20' }, { name: 'Afternoon', starts_at: soon(6 * D + 5 * H), ends_at: soon(6 * D + 8 * H), capacity: '40' }]);
    const session = await db.val(`select id from public.ev_sessions where event_id = $1 and name = 'Morning'`, [e]), hold = async (k, participant, places) => (await as('emp', 'booking.hold', { session_id: session, request_key: k, participant, contact: 'On file', places })).booking_id;
    await as('emp', 'booking.confirm', { booking_id: await hold('s1', 'Sample school class', 12) }); await as('emp', 'booking.confirm', { booking_id: await hold('s2', 'Sample family', 4) }); await hold('s3', 'Sample visitor', 2); await as('emp', 'booking.cancel', { booking_id: await hold('s4', 'Sample guest', 1), reason: 'Cannot come' });
    const first = await db.val(`select l.ref from public.ev_places l join public.ev_bookings b on b.id = l.booking_id where b.session_id = $1 order by l.ref limit 1`, [session]); await as('emp', 'booking.enter', { event_id: e, session_id: session, registration: first, entrance: 'Main door' });
    await as('emp', 'booking.exception', { session_id: session, requested: 10, proposal: 'Offer the afternoon first. The hall has 10 more chairs' });
    await plan('Night tour of the fountain', [{ name: 'Tour', starts_at: soon(9 * D), ends_at: soon(9 * D + 2 * H), capacity: '15' }], { closes_at: soon(8 * D), paid: true, price: 300, currency: 'ETB' }, false);
  });

  await step('bidding', async () => {
    const rules = async (name, direction) => (await as('lead', 'bidding.rules', { name, direction, tie_rule: 'earliest', second_rule: 'receipt', withdrawal: 'until_close', extend_minutes: 0, fees: 'None', disputes: 'To the reviewer within five days' })).rule_id;
    const sale = await rules('Sale of used equipment', 'highest'); await decide(await request('bd_rule', sale), 'burook', 'samuel'); await rules('Transport of panels', 'lowest');
    const account = async (name, o = {}, go = true) => { const a = (await as('emp', 'bidding.account', { name, contact: 'On file', people: [], ...o })).account_id; if (go) await as('lead', 'bidding.account', { account_id: a, state: 'active', note: 'Papers seen' }); return a; };
    const own = await account('Luxurycon', { is_company: true, people: [id('doc')] }), a = await account('Sample trader one'), b = await account('Sample trader two'); await account('Sample trader three', {}, false);
    const lot = async (title, o = {}, go = true) => { const l = (await as('emp', 'bidding.listing', { seller_id: own, rule_id: sale, title, description: 'One pump with its base frame', ownership: 'Listed in our stock', location: 'Sample main store', quantity: 1, unit: 'piece', condition: 'Used, works when tested', uncertain: 'Running hours are not known', inspection: 'On working days after a call', currency: 'ETB', limit_amount: 20000, step: 500, eligibility: 'Checked accounts', opens_at: soon(-D), closes_at: soon(4 * D), reviewer_id: id('rev'), ...o })).listing_id; if (go) await as('lead', 'bidding.publish', { listing_id: l }); return l; };
    const offer = (listing_id, account_id, amount, k) => as('emp', 'bidding.offer', { listing_id, account_id, amount, request_key: k, revision: 1 });
    const l1 = await lot('Used drain pump'); await offer(l1, a, 21000, 'a1'); await offer(l1, b, 23500, 'b1');
    const l2 = await lot('Old workshop crane', { description: 'One hand crane for two tons, with its chain' }); await offer(l2, a, 40000, 'a2'); await offer(l2, b, 38000, 'b2'); await db.q(`update public.bd_listings set closes_at = clock_timestamp() where id = $1`, [l2]); await as('lead', 'bidding.close', { listing_id: l2 });
    await lot('Two used hoists', { description: 'Two chain hoists', quantity: 2, opens_at: soon(D) }, false);
  });

  await step('units and equipped spaces', async () => {
    const tower = await flows.executingProject(db, { name: 'Harbour residence (local test data)', client: 'Harbour Homes', packages: [{ code: 'WP1', name: 'Structure', weight: 70, measurement: 'quantity', unit: 'floor', baseline_quantity: 10 }, { code: 'WP2', name: 'Show room handover', weight: 30, measurement: 'milestone' }] });
    await db.grantRole('rev', { role: 'REV', scope_type: 'project', project_id: tower.id });
    const drawing = await paper('eng', 'Floor plan', tower.id), unit = async (floor, code, o = {}) => (await as('pm', 'estate.unit', { project_id: tower.id, building: 'Tower 1', floor, code, area: 88, area_basis: 'Net area from the plan', drawing_id: drawing, ...o })).unit_id;
    const u = {}; for (const [f, c, label] of [['12', '1201', 'Lake view'], ['12', '1202', null], ['12', '1203', null], ['11', '1101', null], ['11', '1102', 'Corner'], ['1', 'Lobby', null]]) u[c] = await unit(f, c, { label, ...(c === 'Lobby' ? { kind: 'shared', shared_with: 'All owners' } : {}) });
    for (const c of ['1201', '1202', '1203', '1101']) await as('burook', 'estate.offer', { unit_id: u[c], available: true, reason: 'Released for sale' });
    for (const [c, states] of [['1201', ['designed', 'building']], ['1202', ['designed']], ['1101', ['designed', 'building']]]) for (const state of states) await as('pm', 'estate.build', { unit_id: u[c], state, reason: 'Sample step', document_id: drawing });
    const hold = async (c, purchaser, go = true) => { const h = await as('pm', 'estate.hold', { unit_id: u[c], purchaser, contact: 'On file', terms: 'Seven days to sign', ends_at: soon(7 * D), manager_id: id('burook') }); if (go) await decide(h.request_id ?? await request('es_hold', h.hold_id), 'burook'); return h.hold_id; };
    const h = await hold('1201', 'Sample purchaser one'); await as('burook', 'estate.settle', { hold_id: h, outcome: 'allocate', agreement_ref: 'SAMPLE-SA-1', document_id: await paper('doc', 'Signed sale agreement', tower.id), reason: 'Signed by both' });
    const pay = async (hold_id, title, due, amount) => (await as('acc', 'estate.payment', { hold_id, title, due_event: 'Agreement signed', due_on: await day(due), amount, currency: 'ETB' })).payment_id;
    const y = await pay(h, 'Deposit', 0, 200000); await as('acc', 'estate.payment', { payment_id: y, receipt_ref: 'SAMPLE-BANK-1', received_on: await day(0), received: 200000 }); await pay(h, 'Second part', 40, 300000);
    await hold('1202', 'Sample purchaser two'); await hold('1203', 'Sample purchaser three', false);
    await as('pm', 'estate.change', { unit_id: u['1201'], request: 'Move the wall between kitchen and hall by 40 cm', services: 'Two sockets and one water pipe', package_ids: [tower.packages[0]] });

    const z = (await as('pm', 'space.zone', { project_id: tower.id, name: 'Water show room', package_id: tower.packages[1] })).zone_id, [w1, w2] = tower.packages;
    const give = async (title, required, due) => (await as('pm', 'space.interface', { zone_id: z, title, from_package_id: w1, to_package_id: w2, required, giver_id: id('eng'), receiver_id: id('pm'), due_on: await day(due) })).interface_id;
    const g1 = await give('Power for the projectors', 'Tested supply, 16 A, at both walls', 1), g2 = await give('Dry room', 'Humidity below 60 percent for three days', 2); await give('Network point', 'Tested line to the player', 5);
    await as('eng', 'space.interface', { interface_id: g1, step: 'submit', document_id: await paper('eng', 'Supply test', tower.id) }); await as('pm', 'space.interface', { interface_id: g1, step: 'verify', answer: 'Measured at both walls' });
    await as('eng', 'space.interface', { interface_id: g2, step: 'submit', document_id: await paper('eng', 'Humidity record', tower.id) });
    const setup = { place: 'North wall', equipment_ref: 'Projector P1', drawing_id: drawing, software_ref: 'Scene player 4', setting_ref: 'Scene set A', rollback_ref: 'Scene set 0', owner_id: id('emp') };
    const c = (await as('pm', 'space.config', { zone_id: z, ...setup, reason: 'First installation', checks: [{ title: 'Picture', basis: 'equipment', reviewer_id: id('rev') }, { title: 'Sound level', basis: 'setting', reviewer_id: id('rev') }] })).config_id;
    for (const k of await db.q('select id from public.sp_checks where config_id = $1', [c])) await as('rev', 'space.check', { check_id: k.id, result: 'pass', note: 'Good from every seat', document_id: await paper('rev', 'Room test record', tower.id) });
    await as('pm', 'space.config', { config_id: c, ...setup, equipment_ref: 'Projector P2', reason: 'The first one failed', rationale: 'The sound was not touched' });
  });
}
