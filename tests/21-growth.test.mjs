// Volume 17: manufacturing, software products and expansion. The XT numbers are the acceptance
// tests of the volume; the worked cases are checked with their expected quantities and amounts.
import { test, before, after, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { createDb } from './helpers/db.mjs';
import * as f from './helpers/flows.mjs';

let db, P, A, B, store, siteA, siteB, shop, center, cost;
const day = f.dayIn;
const ago = (minutes) => new Date(Date.now() - minutes * 60000).toISOString();
const ahead = (minutes) => new Date(Date.now() + minutes * 60000).toISOString();
const KEYS = ['lead', 'eng', 'eng2', 'rev', 'keep', 'keep2', 'acc', 'op', 'plan', 'dev', 'it', 'pm'];

async function refused(who, op, payload, code, re) {
  const r = await db.as(who).cmd(op, payload);
  assert.equal(r.ok, false, `${op} should be refused for ${who}`);
  if (code) assert.equal(r.code, code, `${op}: ${r.code} ${r.message}`);
  if (re) assert.match(r.message, re);
  return r;
}
const paper = async (who, title, project = null, cls = project ? 'FILE.A36' : 'FILE.C06') => (await db.addDocument(who, { title, class_code: cls, project_id: project })).document_id;
const request = (type, id) => db.val(`select id from public.approval_requests where subject_type = $1 and subject_id = $2 and state = 'open' limit 1`, [type, id]);
const place = async (name, kind = 'store', project_id = null) => (await db.as('burook').ok('stock.place', { name, kind, project_id, custodian_id: P.keep, backup_id: P.keep2 })).location_id;
const release = (o = {}) => db.val(`insert into public.ro_releases (ref, title, scope, build, coordinator_id, backup_id, state, created_by, created_at) values ($1, 'Function release', 'One function', 'b1', $2, $3, $4, $2, coalesce($5::timestamptz, now())) returning id`, [`LC-REL-${randomUUID().slice(0, 8)}`, P.burook, P.samuel, o.state ?? 'live', o.at ?? null]);
const proposal = (code, o = {}) => ({ code, kind: 'trial', problem: 'The present way loses time', cases: ['Case of last week'], effort: 'Four hours a week', gain: 'Two hours a week', cost_owner_id: P.samuel, evidence: 'Weekly notes', workflows: 'Stock and tasks', stop_rule: 'Stop at the first unexplained difference', pilot_owner_id: P.lead, alternate_id: P.pm, people: [...KEYS.map((k) => P[k]), P.burook, P.samuel], location_ids: [shop, store].filter(Boolean), products: [], starts_on: day(0), ends_on: day(60), ...o });
async function switchOn(code, o = {}) {
  const r = await db.as('lead').ok('growth.propose', proposal(code, o));
  await db.decideAll(await request('ex_record', r.record_id), 'burook', 'samuel');
  const z = await release();
  assert.deepEqual((await db.as('burook').rpc('get_release', [z])).items, [], 'a release without counted records still opens');
  await db.as('burook').ok('growth.activate', { record_id: r.record_id, release_id: z });
  return r.record_id;
}
async function openUnit(o) {
  const u = await db.as('burook').ok('growth.unit', { lead_id: P.lead, alternate_id: P.pm, purpose: 'Workshop trial', ...o });
  for (const s of await db.q('select * from public.ex_steps where unit_id = $1', [u.unit_id])) {
    const owner = s.by_finance ? 'acc' : 'op';
    await db.as('lead').ok('growth.assign', { step_id: s.id, owner_id: P[owner], due_on: day(3) });
    await db.as(owner).ok('growth.step', { step_id: s.id, note: 'Arranged', document_id: await paper(owner, `Proof ${s.code}`) });
    await db.as(s.by_finance ? 'samuel' : 'lead').ok('growth.check', { step_id: s.id, outcome: 'accept' });
  }
  await db.as('burook').ok('growth.open', { unit_id: u.unit_id });
  return u.unit_id;
}
async function item(name, o = {}) {
  const r = await db.as('keep').ok('item.save', { name, category: 'component', tracking: 'quantity', unit: 'piece', model: `${name} M1`, specification: `${name} to the data sheet`, technical: true, aliases: [], parts: [], ...o });
  const s = await db.as('keep').ok('item.submit', { item_id: r.item_id, difference: 'A different article' });
  await db.decideAll(s.request_id, 'rev');
  return r.item_id;
}
const supply = async (item_id, quantity, o = {}) => (await db.as('keep').ok('supply.save', { item_id, quantity, supplier: 'Aqua Trade', order_reference: 'PO-114', buyer_id: P.eng2, location_id: store, expected_on: day(3), ...o })).supply_id;
async function stocked(item_id, quantity, o = {}) {
  const location_id = o.location_id ?? store;
  const s = await supply(item_id, quantity, { location_id });
  const r = await db.as('keep').ok('supply.receive', { supply_id: s, quantity, serials: [], ...o.receive });
  for (const b of r.batch_ids) await db.as('eng').ok('stock.assess', { batch_id: b, location_id, accepted: quantity, held: 0, rejected: 0, document_id: await paper('eng', 'Inspection record') });
  return r.batch_ids[0];
}
const bal = async (batch, status, loc = null) => Number(await db.val(`select coalesce(sum(quantity), 0) from public.stock_balances where batch_id = $1 and status = $2 and ($3::uuid is null or location_id = $3)`, [batch, status, loc]));
let revision = 0;
async function definition(item_id, { materials, operations, checks, ...o } = {}, submit = true) {
  const d = await db.as('eng').ok('workshop.definition', { item_id, revision: `R${++revision}`, drawing_id: await paper('eng', 'Workshop drawing', null, 'FILE.C06'), effective_from: day(0), owner_id: P.eng, ...o });
  if (materials) await db.as('eng').ok('workshop.materials', { definition_id: d.definition_id, lines: materials });
  await db.as('eng').ok('workshop.operations', { definition_id: d.definition_id, lines: operations ?? [{ title: 'Assemble', center_id: center, setup_minutes: '30', run_minutes: '30' }] });
  await db.as('eng').ok('workshop.checks', { definition_id: d.definition_id, lines: checks ?? [{ title: 'Pressure', method: 'Gauge', unit: 'bar', rule: '4 to 6 bar', low: '4', high: '6', sample: 'Every unit', reviewer_id: P.rev, failure: 'Hold and tell the engineer' }] });
  if (submit) { await db.as('eng').ok('workshop.definition_submit', { definition_id: d.definition_id }); await db.decideAll(await request('ws_definition', d.definition_id), 'burook', 'samuel'); }
  return d.definition_id;
}
async function order(definition_id, quantity, o = {}, go = true) {
  const r = await db.as('plan').ok('workshop.order', { origin: 'project', definition_id, quantity, workshop_id: shop && shopUnit, cost_center_id: cost, engineer_id: P.eng, reason: 'Needed on site', route: 'make', route_reason: 'Own capacity is free', may_split: true, starts_on: day(1), due_on: day(20), lines: [{ project_id: A.id, package_id: A.packages[0], quantity: String(quantity), destination_id: siteA }], ...o });
  if (!go) return r.order_id;
  const s = await db.as('plan').ok('workshop.submit', { order_id: r.order_id });
  await db.decideAll(s.request_id, 'burook', 'samuel', 'pm');
  await db.as('lead').ok('workshop.release', { order_id: r.order_id, operator_id: P.op });
  return r.order_id;
}
let shopUnit;
let clock = 60 * 24 * 20;
/** Work of the operator on the only open step, at a time nobody used yet. */
async function work(order_id, o = {}, who = 'op', minutes = 30) {
  const step = o.step_id ?? await db.val('select id from public.ws_steps where order_id = $1 and ended_at is null order by seq limit 1', [order_id]);
  clock -= minutes + 5;
  return db.as(who).ok('workshop.run', { step_id: step, started_at: ago(clock + minutes), stopped_at: ago(clock), note: 'Done as drawn', ...o });
}
const units = (order_id) => db.q('select * from public.ws_units where order_id = $1 order by no', [order_id]);
const values = async (unit_id, value = '5') => (await db.q('select c.id from public.ws_checks c join public.ws_parts t on t.definition_id = c.definition_id join public.ws_units u on u.part_id = t.id where u.id = $1', [unit_id])).map((c) => ({ check_id: c.id, value }));
const inspect = async (unit_id, result = 'pass', o = {}) => db.as('rev').ok('workshop.inspect', { unit_id, result, values: await values(unit_id, result === 'pass' ? '5' : '2'), document_id: await paper('rev', 'Test record'), note: result === 'pass' ? null : 'Leaks', review_on: day(2), ...o });
async function made(order_id, serials) {
  const u = (await units(order_id)).slice(0, serials.length);
  await work(order_id, { unit_ids: u.map((x) => x.id) });
  await db.as('op').ok('workshop.finish', { order_id, lines: u.map((x, i) => ({ unit_id: x.id, serial: serials[i] })) });
  return u.map((x) => x.id);
}
/** Material set aside, issued to the operator and received. */
async function draw(order_id, item_id, batch_id, quantity) {
  const demand_id = await db.val('select demand_id from public.ws_needs where order_id = $1 and item_id = $2', [order_id, item_id]);
  await db.as('keep').ok('demand.reserve', { demand_id, location_id: store, quantity, batch_id });
  const reservation_id = await db.val('select id from public.stock_reservations where demand_id = $1 and open_quantity > 0 limit 1', [demand_id]);
  const k = await db.as('keep').ok('issue.send', { location_id: store, batch_id, quantity, purpose: 'consumption', holder_id: P.op, reservation_id });
  await db.as('op').ok('issue.receive', { issue_id: k.issue_id, quantity });
  return k.issue_id;
}

before(async () => {
  db = await createDb();
  await f.cast(db);
  await db.addPerson('lead', 'Abel Worku');
  await db.addPerson('eng2', 'Ruth Haile', { roles: [{ role: 'ENG' }] });
  await db.addPerson('keep', 'Yonas Desta', { roles: [{ role: 'STORE' }] });
  await db.addPerson('keep2', 'Sara Mulu', { roles: [{ role: 'STORE' }] });
  await db.addPerson('acc', 'Bethel Assefa', { division: 'AIT', roles: [{ role: 'ACC' }] });
  await db.addPerson('op', 'Kaleb Tilahun');
  await db.addPerson('plan', 'Lidya Bekele');
  await db.addPerson('dev', 'Nahom Girma', { division: 'AIT', roles: [{ role: 'DEV' }] });
  await db.addPerson('it', 'Eden Tadesse', { division: 'AIT', roles: [{ role: 'IT' }] });
  await db.addPerson('out', 'Marta Lemma', { division: 'CIV' });
  P = Object.fromEntries(Object.entries(db.people).map(([k, v]) => [k, v.id]));
  A = await f.executingProject(db, { name: 'Lakeside fountain', client: 'Lakeside Hotels', packages: [{ code: 'WP1', name: 'Pump sets', weight: 60, measurement: 'quantity', unit: 'set', baseline_quantity: 10 }, { code: 'WP2', name: 'Show room', weight: 40, measurement: 'milestone' }] });
  B = await f.executingProject(db, { name: 'Airport fountain', client: 'Airport Group' });
  store = await place('Main store');
  siteA = await place('Lakeside site store', 'site', A.id);
  siteB = await place('Airport site store', 'site', B.id);
});
after(() => db.close());
afterEach(async () => { assert.deepEqual(await db.q('select * from app.stock_integrity()'), []); });

test('XT01: every optional function is off, needs its own approval and a fresh release, and works only for the named group', async () => {
  const home = await db.as('emp').rpc('growth_home');
  assert.equal(home.functions.length, 12);
  assert.ok(home.functions.every((x) => x.mode === 'off'));
  assert.deepEqual(Object.values(await db.as('emp').rpc('growth_mine')).filter(Boolean), []);
  await refused('eng', 'workshop.definition', { item_id: randomUUID(), revision: 'R1', drawing_id: randomUUID(), effective_from: day(0), owner_id: P.eng }, null);
  await refused('lead', 'software.product', { name: 'X', purpose: 'x', lead_id: P.lead, support_id: P.pm, data_classes: 'x', environments: 'x' }, 'policy_hold', /switched off/);
  await refused('lead', 'booking.organizer', { name: 'X', contact: 'x', support_id: P.pm, operators: [P.lead] }, 'policy_hold', /switched off/);

  await refused('lead', 'growth.propose', proposal('EX12', { stop_rule: null }), 'missing_fields');
  await refused('lead', 'growth.propose', proposal('EX12', { kind: 'use' }), 'missing_evidence');
  const early = await release();
  await new Promise((r) => setTimeout(r, 15));
  const r = await db.as('lead').ok('growth.propose', proposal('EX12', { funding_amount: 50000, currency: 'ETB', funding_ref: 'BUD-1', people: [P.lead, P.burook] }));
  const q = await request('ex_record', r.record_id);
  assert.deepEqual((await db.gates(q)).map((g) => g.requirement).sort(), ['FIN', 'MGT']);
  await refused('burook', 'growth.activate', { record_id: r.record_id, release_id: early }, 'policy_hold');
  await db.decideAll(q, 'burook', 'samuel');
  assert.equal((await db.as('emp').rpc('growth_home')).functions.find((x) => x.code === 'EX12').mode, 'approved');
  await refused('burook', 'growth.unit', { kind: 'location', name: 'x', lead_id: P.lead, purpose: 'x' }, 'policy_hold');
  await refused('burook', 'growth.activate', { record_id: r.record_id, release_id: early }, 'policy_hold', /fresh release/);
  await refused('burook', 'growth.activate', { record_id: r.record_id, release_id: await release({ state: 'preparing' }) }, 'policy_hold');
  await refused('lead', 'growth.activate', { record_id: r.record_id, release_id: await release() }, 'forbidden');
  const live = await release();
  await db.as('burook').ok('growth.activate', { record_id: r.record_id, release_id: live });
  assert.equal(await db.val(`select app.ex_in($1, 'EX12')`, [P.lead]), true);
  assert.equal(await db.val(`select app.ex_in($1, 'EX12')`, [P.out]), false);
  await db.as('lead').ok('growth.stop', { record_id: r.record_id, reason: 'Checking the way to stop' });
  assert.equal((await db.as('lead').rpc('get_growth', ['EX12'])).mode, 'stopped');
  await refused('lead', 'growth.restart', { record_id: r.record_id, settled: 'Nothing was open' }, 'forbidden');
  await db.as('burook').ok('growth.restart', { record_id: r.record_id, settled: 'Nothing was open' });
  // the same release cannot carry a second function
  const two = await db.as('lead').ok('growth.propose', proposal('EX02'));
  await db.decideAll(await request('ex_record', two.record_id), 'burook', 'samuel');
  await refused('burook', 'growth.activate', { record_id: two.record_id, release_id: live }, 'policy_hold');
  // rates are built from summed counts, and nothing measured gives no rate
  await refused('lead', 'growth.measure', { record_id: r.record_id, basis: 'before', from_on: day(-7), to_on: day(1), cases: 1, handling_minutes: 1, checking_minutes: 0, corrections: 0, unresolved: 0, support_minutes: 0 }, 'invalid_input');
  for (const [cases, minutes] of [[1, 100], [99, 99]]) await db.as('lead').ok('growth.measure', { record_id: r.record_id, basis: 'before', from_on: day(-7), to_on: day(-1), cases, handling_minutes: minutes, checking_minutes: 0, corrections: 0, unresolved: 0, support_minutes: 0 });
  const g = await db.as('lead').rpc('get_growth', ['EX12']);
  assert.equal(Number(g.before.minutes_per_case), 2);
  assert.equal(g.trial_sum.minutes_per_case, undefined);
  assert.deepEqual((await db.as('out').rpc('get_growth', ['EX12'])).revisions, [], 'outside the group only the outline is visible');
});

test('XT22 and XT23a: a place opens only when every setup step is checked by someone else, and its routing is reversible', async () => {
  shop = await place('Bole workshop');
  for (const c of ['EX01', 'EX02', 'EX03', 'EX04', 'EX05']) await switchOn(c);
  const u = await db.as('burook').ok('growth.unit', { kind: 'location', name: 'Bole workshop', location_id: shop, lead_id: P.lead, alternate_id: P.pm, purpose: 'Workshop trial' });
  await refused('burook', 'growth.open', { unit_id: u.unit_id }, 'policy_hold', /Still open/);
  const s = await db.one(`select * from public.ex_steps where unit_id = $1 and code = 'support'`, [u.unit_id]);
  await db.as('lead').ok('growth.assign', { step_id: s.id, owner_id: P.lead, due_on: day(3) });
  assert.ok((await db.as('lead').rpc('my_work')).next.some((n) => n.type === 'ex_unit'));
  await db.as('lead').ok('growth.step', { step_id: s.id, note: 'Arranged' });
  await refused('lead', 'growth.check', { step_id: s.id, outcome: 'accept' }, 'forbidden');
  await db.as('burook').ok('growth.close', { unit_id: u.unit_id, reason: 'Entered for practice' });
  shopUnit = await openUnit({ kind: 'location', name: 'Workshop Bole', location_id: shop });
  center = await openUnit({ kind: 'work_center', name: 'Assembly bench', parent_id: shopUnit, capability: 'assembly', shift_starts: '08:00', shift_minutes: 480 });
  cost = await openUnit({ kind: 'cost_center', name: 'Workshop cost', finance_map: 'Account 5100' });

  assert.equal(await db.val(`select app.unit_authority('TEC', $1)`, [shopUnit]), P.burook);
  const route = await db.as('burook').ok('growth.route', { unit_id: shopUnit, tec_holder_id: P.samuel, fin_holder_id: P.burook, reason: 'Trial of a separate routing', ends_at: ahead(60 * 24) });
  assert.equal(await db.val(`select app.unit_authority('TEC', $1)`, [shopUnit]), P.burook, 'one manager alone changes nothing');
  await db.decideAll(route.request_id, 'samuel');
  assert.equal(await db.val(`select app.unit_authority('TEC', $1)`, [shopUnit]), P.samuel);
  assert.equal(await db.val(`select app.is_authority_holder($1, 'TEC')`, [P.burook]), true, 'the rest of the company keeps its routing');
  await db.q(`update public.authority_assignments set valid_until = now() where unit_id = $1`, [shopUnit]);
  assert.equal(await db.val(`select app.unit_authority('TEC', $1)`, [shopUnit]), P.burook);
  assert.equal((await db.as('lead').rpc('get_growth_unit', [shopUnit])).state, 'open');
});

let fitting, pipe, panel, panelDef;
test('XT02: a material list that contains itself is refused and the path is shown', async () => {
  fitting = await item('Fitting'); pipe = await item('Steel pipe', { unit: 'metre', category: 'material', tracking: 'reel' }).catch(() => item('Steel pipe', { unit: 'metre' }));
  panel = await item('Pump panel', { tracking: 'serial', category: 'equipment' });
  const frame = await item('Panel frame');
  const a = await definition(panel, { materials: [{ item_id: frame, quantity: '1', unit: 'piece' }] });
  const b = await definition(frame, { materials: [{ item_id: panel, quantity: '1', unit: 'piece' }] }, false);
  const r = await refused('eng', 'workshop.definition_submit', { definition_id: b }, 'policy_hold', /Pump panel/);
  assert.match(r.message, /Panel frame/);
  assert.match((await db.as('eng').rpc('get_workshop_definition', [b])).cycle, /Panel frame.*Pump panel.*Panel frame/);
  await refused('rev', 'workshop.definition_withdraw', { definition_id: a, reason: 'x' }, 'forbidden');
  await db.as('eng').ok('workshop.definition_withdraw', { definition_id: a, reason: 'Replaced by the fitting version' });
  // an unknown conversion and a missing reviewer also hold the definition
  const c = await definition(panel, { materials: [{ item_id: fitting, quantity: '1', unit: 'box' }], checks: [{ title: 'Pressure', method: 'Gauge', rule: '4 to 6 bar' }] }, false);
  await refused('eng', 'workshop.definition_submit', { definition_id: c }, 'policy_hold', /how many piece are in one box/);
  panelDef = await definition(panel, { materials: [{ item_id: fitting, quantity: '4', unit: 'piece' }] });
});

test('XT04: 40 needed, 28 accepted, 8 set aside elsewhere and 12 due leave 8 short; a late delivery makes it 20 on the same case', async () => {
  const batch = await stocked(fitting, 28);
  const other = await db.as('pm').ok('demand.save', { project_id: A.id, item_id: fitting, quantity: 8, intended_use: 'Basin', needed_on: day(5) });
  await db.as('keep').ok('demand.reserve', { demand_id: other.demand_id, location_id: store, quantity: 8, batch_id: batch });
  const due = await supply(fitting, 12, { expected_on: day(0) });
  await assert.rejects(order(panelDef, 10), /Choose a project you take part in for line 1/, 'the planner has no part in the project yet');
  for (const x of [A, B]) await db.grantRole('plan', { role: 'DOC', scope_type: 'project', project_id: x.id });
  const id = await order(panelDef, 10);
  let n = (await db.as('plan').rpc('get_workshop_order', [id])).needs[0];
  assert.deepEqual([n.supply.need, n.supply.on_hand, n.supply.reserved_elsewhere, n.supply.due, n.supply.short].map(Number), [40, 28, 8, 12, 8]);
  const first = await db.one('select * from public.ws_shortages where need_id = $1', [n.id]);
  assert.equal(Number(first.quantity), 8);
  await db.q('update public.stock_supplies set expected_on = $2 where id = $1', [due, day(9)]);
  await db.service().q('select public.worker_tick()');
  const all = await db.q('select * from public.ws_shortages where need_id = $1', [n.id]);
  assert.equal(all.length, 1); assert.equal(all[0].id, first.id); assert.equal(Number(all[0].quantity), 20);
  assert.equal(await db.val(`select count(*)::int from public.exceptions where dedupe_key = $1 and state = 'open'`, [`ws-short:${n.id}`]), 1);
  assert.ok((await db.as('plan').rpc('my_work')).next.some((x) => x.type === 'ws_order' && /missing material/.test(x.action)));
  await db.as('lead').ok('workshop.close', { order_id: id, cancel: true, note: 'Only the shortage was checked' });
  assert.equal(await db.val(`select count(*)::int from public.exceptions where dedupe_key = $1 and state = 'open'`, [`ws-short:${n.id}`]), 0);
});

test('XT05: twelve pieces of 2 m do not give one unbroken run of 3 m, although 24 m are in stock', async () => {
  const cable = await item('Copper pipe', { unit: 'metre', tracking: 'reel', category: 'component' });
  for (let i = 0; i < 12; i++) await stocked(cable, 2, { receive: { serials: [`CP-${i}`] } }).catch(async () => stocked(cable, 2));
  const x = await db.val('select app.ws_supply($1, 3, 3, 3, $2::date)', [cable, day(5)]);
  assert.equal(Number(x.on_hand), 24); assert.equal(Number(x.short), 0);
  assert.equal(x.pieces_needed, 1); assert.equal(x.pieces_possible, 0); assert.equal(x.pieces_short, 1); assert.equal(Number(x.longest), 2);
});

test('XT06: 300 free minutes are 30 short for ten units; nine fit when the batch is split; overlapping stops count once', async () => {
  let d = 1; while (!(await db.val('select app.is_working_day($1::date)', [day(d)]))) d++;
  const at = (h, m = 0) => `${day(d)}T${String(h).padStart(2, '0')}:${String(m).padStart(2, '0')}:00+03:00`;
  await db.as('lead').ok('workshop.downtime', { center_id: center, starts_at: at(8), ends_at: at(9), reason: 'Maintenance' });
  await db.as('lead').ok('workshop.downtime', { center_id: center, starts_at: at(8, 30), ends_at: at(9), reason: 'Power cut' });
  assert.equal(Number((await db.val('select app.ws_capacity($1, $2::date, 0, 0, 0)', [center, day(d)])).down), 60);
  await db.as('lead').ok('workshop.downtime', { center_id: center, starts_at: at(9), ends_at: at(11), reason: 'Another job' });
  const c = await db.val('select app.ws_capacity($1, $2::date, 30, 30, 10)', [center, day(d)]);
  assert.deepEqual([c.free, c.needed, c.short, c.fits].map(Number), [300, 330, 30, 9]);
  const id = await order(panelDef, 10);
  const step = await db.val('select id from public.ws_steps where order_id = $1', [id]);
  await refused('lead', 'workshop.book', { step_id: step, starts_at: at(11), quantity: 10, person_id: P.op }, 'policy_hold', /30 short\. 9 would fit/);
  await db.as('lead').ok('workshop.book', { step_id: step, starts_at: at(11), quantity: 9, person_id: P.op });
  await refused('lead', 'workshop.book', { step_id: step, starts_at: at(12), quantity: 1, person_id: P.op }, 'policy_hold');
  await db.as('lead').ok('workshop.close', { order_id: id, cancel: true, note: 'Only the capacity was checked' });
});

test('XT03: a new drawing after four units started waits for a decision, then only the rest follows the new revision', async () => {
  const id = await order(panelDef, 10);
  const all = await units(id);
  await work(id, { unit_ids: all.slice(0, 4).map((u) => u.id) });
  const next = await definition(panel, { materials: [{ item_id: fitting, quantity: '5', unit: 'piece' }] });
  const c = await db.as('eng').ok('workshop.change', { order_id: id, definition_id: next, reason: 'Larger bracket', effects: 'One more fitting' });
  const row = await db.one('select * from public.ws_changes where id = $1', [c.change_id]);
  assert.deepEqual([Number(row.started), Number(row.outstanding)], [4, 6]);
  await assert.rejects(work(id, { unit_ids: [all[4].id] }), /decision|cannot be worked/);
  await refused('burook', 'workshop.change_decide', { change_id: c.change_id, stay: all.slice(0, 3).map((u) => u.id), rework: [], decision: 'Keep' }, 'missing_fields', /every started unit/);
  await refused('samuel', 'workshop.change_decide', { change_id: c.change_id, stay: all.slice(0, 4).map((u) => u.id), rework: [], decision: 'Keep' }, 'forbidden');
  await db.as('burook').ok('workshop.change_decide', { change_id: c.change_id, stay: all.slice(0, 4).map((u) => u.id), rework: [], decision: 'The four units stay as built' });
  await db.as('lead').ok('workshop.restart', { change_id: c.change_id, receipt: 'New drawing at the bench' });
  const parts = await db.q('select definition_id, quantity from public.ws_parts where order_id = $1 and ended_at is null order by created_at', [id]);
  assert.deepEqual(parts.map((x) => [x.definition_id, Number(x.quantity)]), [[panelDef, 4], [next, 6]]);
  assert.equal(Number(await db.val('select gross from public.ws_needs where order_id = $1 and ended_at is null', [id])), 4 * 4 + 6 * 5);
  assert.equal((await db.as('lead').rpc('get_workshop_order', [id])).parts.length, 2);
  await db.q(`update public.ws_units set state = 'cancelled' where order_id = $1`, [id]);
  await db.as('lead').ok('workshop.time', { order_id: id, outcome: 'accept', run_ids: (await db.q('select id from public.ws_runs where order_id = $1', [id])).map((r) => r.id) });
  await db.as('lead').ok('workshop.close', { order_id: id, cancel: true, note: 'Only the change was checked' });
});

let panelOrder, panelUnits;
test('XT07 and XT08: 30 m issued are 24 in units, 4 offcut, 1 uncut and 1 lost; the installed serial leads back to the lot and the lot to the site', async () => {
  const bar = await item('Aluminium profile', { unit: 'metre', whole_units: false });
  const lot = await stocked(bar, 60, { receive: { lot_no: 'AL-7' } });
  // ten pieces of 2.4 m with 1 m for the cuts are 25 m
  const exact = await order(await definition(panel, { materials: [{ item_id: bar, quantity: '2.4', unit: 'metre', allowance: '0.1' }] }), 10);
  assert.equal(Number(await db.val('select gross from public.ws_needs where order_id = $1', [exact])), 25);
  await db.as('lead').ok('workshop.close', { order_id: exact, cancel: true, note: 'Only the quantity was checked' });
  const def = await definition(panel, { materials: [{ item_id: bar, quantity: '2.4', unit: 'metre', allowance: '0.6' }] });
  panelOrder = await order(def, 10);
  const issue = await draw(panelOrder, bar, lot, 30);
  panelUnits = await made(panelOrder, Array.from({ length: 10 }, (_, i) => `PP-${i + 1}`));
  await refused('op', 'workshop.use', { issue_id: issue, unit_ids: panelUnits, used: 31 }, 'invalid_input');
  await db.as('op').ok('workshop.use', { issue_id: issue, unit_ids: panelUnits, used: 24, offcuts: ['4'], uncut: 1, loss: 1, note: 'Saw cuts' });
  await refused('rev', 'workshop.sign', { order_id: panelOrder }, 'policy_hold', /waiting for confirmation/);
  for (const c of await db.q(`select distinct on (c.id) c.*, u.kind as use_kind from public.stock_closings c join public.ws_uses u on u.closing_id = c.id where u.order_id = $1`, [panelOrder])) {
    if (['offcut', 'uncut'].includes(c.use_kind)) await db.as('keep').ok('issue.accept', { closing_id: c.id, good: c.quantity, poor: 0, missing_parts: [] });
    else await db.as('rev').ok('issue.confirm', { closing_id: c.id, outcome: 'accept' });
  }
  const [b] = (await db.as('lead').rpc('get_workshop_order', [panelOrder])).balance;
  assert.deepEqual([b.issued, b.output, b.offcut, b.uncut, b.loss, b.unexplained].map(Number), [30, 24, 4, 1, 1, 0]);
  await refused('op', 'workshop.sign', { order_id: panelOrder }, 'forbidden');
  await db.as('rev').ok('workshop.sign', { order_id: panelOrder });

  // XT09, XT10 and XT24 use the same ten units
  for (const u of panelUnits.slice(0, 8)) await inspect(u);
  await refused('rev', 'workshop.inspect', { unit_id: panelUnits[8], result: 'pass', values: await values(panelUnits[8], '2'), document_id: await paper('rev', 'Record') }, 'policy_hold', /outside the approved rule/);
  await inspect(panelUnits[8], 'hold'); await inspect(panelUnits[9], 'hold');
  const key = randomUUID();
  const line = (await db.q('select id from public.ws_lines where order_id = $1', [panelOrder]))[0].id;
  await refused('keep', 'workshop.dispatch', { order_id: panelOrder, line_id: line, unit_ids: [panelUnits[8]], expected_on: day(2) }, 'policy_hold', /Only accepted/);
  const sent = await db.as('keep').ok('workshop.dispatch', { order_id: panelOrder, line_id: line, unit_ids: panelUnits.slice(0, 7), expected_on: day(2) }, key);
  const twice = await db.as('keep').ok('workshop.dispatch', { order_id: panelOrder, line_id: line, unit_ids: panelUnits.slice(0, 7), expected_on: day(2) }, key);
  assert.deepEqual({ ...twice, replayed: undefined }, { ...sent, replayed: undefined });
  assert.equal(await db.val('select count(*)::int from public.ws_dispatches where order_id = $1', [panelOrder]), 1);
  const o = await db.as('lead').rpc('get_workshop_order', [panelOrder]);
  assert.equal(Number(o.accepted), 8); assert.equal(Number(o.held), 2); assert.equal(o.lines[0].sent, 7);

  const t = await db.as('lead').rpc('workshop_trace', { p_q: 'PP-1' });
  assert.equal(t.found, true); assert.ok(t.made.materials.some((x) => x.lot === 'AL-7'));
  assert.equal(t.made.inspections[0].result, 'pass');
  const back = await db.as('lead').rpc('workshop_trace', { p_q: 'AL-7' });
  assert.equal(back.reaches.length, 10);
  assert.equal((await db.as('lead').rpc('workshop_trace', { p_q: 'nothing' })).found, false);
  assert.equal(await db.as('out').rpc('workshop_trace', { p_q: 'AL-7' }), null);
});

test('XT09 and XT24: a corrected unit adds one accepted unit once, and its first result stays', async () => {
  const u = panelUnits[8];
  const count = async () => Number(await db.val(`select coalesce(sum(m.quantity), 0) from public.stock_moves m join public.ws_units w on w.batch_id = m.batch_id where w.id = $1 and m.kind = 'made'`, [u]).catch(() => NaN));
  await refused('rev', 'workshop.settle', { unit_id: u, decision: 'rework', note: 'New seal' }, 'forbidden');
  await db.as('burook').ok('workshop.settle', { unit_id: u, decision: 'rework', note: 'New seal' });
  await work(panelOrder, { kind: 'rework', unit_ids: [u] });
  const id = randomUUID();
  const payload = { unit_id: u, result: 'pass', values: await values(u), document_id: await paper('rev', 'Second test') };
  const one = await db.as('rev').ok('workshop.inspect', payload, id);
  const two = await db.as('rev').ok('workshop.inspect', payload, id);
  assert.equal(two.batch_id, one.batch_id);
  await refused('rev', 'workshop.inspect', payload, 'invalid_transition', /already accepted/);
  const row = await db.one('select * from public.ws_units where id = $1', [u]);
  assert.equal(row.first_result, 'hold'); assert.equal(row.state, 'accepted');
  assert.equal(await bal(one.batch_id, 'accepted', shop), 1);
  assert.equal((await db.q('select result from public.ws_inspections where unit_id = $1 order by attempt', [u])).map((x) => x.result).join(), 'hold,pass');
  void count;
});

test('A questioned lot reaches every unit and asks each owner, and closes only after all answered', async () => {
  const batch = await db.val(`select id from public.stock_batches where lot_no = 'AL-7'`);
  const q = await db.as('rev').ok('workshop.question', { batch_id: batch, reason: 'The supplier recalls this lot' });
  const cases = await db.q('select * from public.ws_impacts where question_id = $1', [q.question_id]);
  assert.equal(cases.length, 2, 'the site and the workshop');
  await refused('rev', 'workshop.question', { question_id: q.question_id, outcome: 'Fine' }, 'policy_hold');
  for (const c of cases) await db.as(Object.keys(P).find((k) => P[k] === c.owner_id)).ok('workshop.impact', { impact_id: c.id, outcome: 'Checked on site, no fault' });
  await db.as('rev').ok('workshop.question', { question_id: q.question_id, outcome: 'The lot is sound' });
});

test('XT11: 85,000 is 48,000 material, 20,000 labor, 8,000 machine and 9,000 outside, split 59,500 and 25,500', async () => {
  const steel = await item('Steel sheet');
  const lot = await stocked(steel, 60);
  const def = await definition(panel, { materials: [{ item_id: steel, quantity: '6', unit: 'piece' }] });
  const id = await order(def, 10, { lines: [{ project_id: A.id, package_id: A.packages[0], quantity: '7', destination_id: siteA }, { project_id: B.id, package_id: B.packages[0], quantity: '3', destination_id: siteB }] });
  const issue = await draw(id, steel, lot, 60);
  const list = (await units(id)).map((u) => u.id);
  for (let i = 0; i < 10; i++) await work(id, { unit_ids: [list[i]], machine_minutes: 120 }, 'op', 480);
  await db.as('op').ok('workshop.use', { issue_id: issue, unit_ids: list, used: 54, uncut: 6 });
  const closings = await db.q('select distinct u.closing_id, u.kind from public.ws_uses u where u.order_id = $1', [id]);
  for (const c of closings) c.kind === 'uncut' ? await db.as('keep').ok('issue.accept', { closing_id: c.closing_id, good: 6, poor: 0, missing_parts: [] }) : await db.as('rev').ok('issue.confirm', { closing_id: c.closing_id, outcome: 'accept' });
  const out = await db.as('lead').ok('workshop.outside', { order_id: id, vendor: 'Coating House', custodian: 'Their foreman', work: 'Powder coating', reference: 'PO-9', sent_on: day(0), due_on: day(2), condition: 'Clean', document_id: await paper('lead', 'Dispatch'), unit_ids: list });
  await db.as('lead').ok('workshop.outside', { outside_id: out.outside_id, unit_ids: list, condition: 'Good' });
  await db.as('op').ok('workshop.finish', { order_id: id, lines: list.map((u, i) => ({ unit_id: u, serial: `SS-${i}` })) });
  for (const u of list) await inspect(u);
  await db.as('rev').ok('workshop.sign', { order_id: id });
  const runs = (await db.q('select id from public.ws_runs where order_id = $1', [id])).map((r) => r.id);
  await refused('op', 'workshop.time', { order_id: id, run_ids: runs, outcome: 'accept' }, 'forbidden');
  await db.as('lead').ok('workshop.time', { order_id: id, run_ids: runs, outcome: 'accept' });
  const back = closings.find((c) => c.kind === 'uncut').closing_id;
  const sheet = { order_id: id, currency: 'ETB', issued: [{ issue_id: issue, amount: '54000' }], returned: [{ closing_id: back, amount: '6000' }], outside: [{ outside_id: out.outside_id, amount: '9000' }] };
  const open = await db.as('acc').ok('workshop.cost', sheet);
  assert.equal(open.state, 'incomplete', 'a missing rate is never taken as zero');
  for (const [kind, amount] of [['labor', 250], ['machine', 400]]) { const r = await db.as('acc').ok('workshop.rate', { kind, amount, currency: 'ETB', starts_on: day(-60), basis: 'Payroll of last year' }); await db.decideAll(await request('ws_rate', r.rate_id), 'samuel'); }
  const done = await db.as('acc').ok('workshop.cost', sheet);
  const c = await db.one('select * from public.ws_costs where id = $1', [done.cost_id]);
  assert.deepEqual([c.material, c.labor, c.machine, c.external, c.total].map(Number), [48000, 20000, 8000, 9000, 85000]);
  assert.deepEqual(c.allocation.map((x) => Number(x.amount)), [59500, 25500]);
  await db.decideAll(await request('ws_cost', c.id), 'samuel');
  assert.equal((await db.as('op').rpc('get_workshop_order', [id])).costs?.length ?? 0, (await db.val(`select app.ex_in($1, 'EX05')`, [P.op])) ? 2 : 0);
  await refused('lead', 'workshop.close', { order_id: id }, 'policy_hold', /have not left/);
});

test('XT01 stop: material nobody can explain stops the workshop functions until management settles it', async () => {
  const id = await order(panelDef, 1);
  const lot = await stocked(fitting, 40);
  const k = await draw(id, fitting, lot, 4);
  await db.as('op').ok('workshop.difference', { issue_id: k, quantity: 1, note: 'One piece is missing' });
  const home = (await db.as('lead').rpc('growth_home')).functions;
  assert.equal(home.find((x) => x.code === 'EX02').mode, 'stopped'); assert.equal(home.find((x) => x.code === 'EX01').mode, 'on');
  assert.ok((await db.as('burook').rpc('my_work')).next.some((n) => n.type === 'ex_record'));
  for (const c of ['EX02', 'EX03']) await db.as('burook').ok('growth.restart', { record_id: await db.val('select id from public.ex_records where code = $1', [c]), settled: 'Found behind the bench' });
});

const A1 = 'a'.repeat(64), A2 = 'b'.repeat(64), A3 = 'c'.repeat(64);
const points = { install: 'pass', sample: 'pass', saved: 'pass', output: 'pass', licence: 'pass', recovery: 'pass' };
let product, first, second;
const build = async (version, artifact, o = {}) => (await db.as('dev').ok('software.build', { product_id: product, version, source_revision: `rev-${version}`, artifact, environment: 'Windows 11', components: 'Reader 4', tests: '120 checks', limitations: 'No Mac version', rollback_note: 'Install the earlier file', ...o })).build_id;
const prepare = async (build_id, targets, o = {}) => (await db.as('dev').ok('software.release', { build_id, audience: 'Pilot offices', changes: 'Faster layout', test_data: 'Sample project', window_from: ago(60), window_to: ahead(600), observe_until: ahead(1200), operator_id: P.it, reviewer_id: P.rev, targets, ...o })).release_id;
async function approve(release_id, artifact) {
  await db.as('rev').ok('software.verify', { release_id, artifact, ...points, note: 'All six points passed', document_id: await paper('rev', 'Test record') });
  const r = await db.as('dev').ok('software.submit', { release_id });
  await db.decideAll(r.request_id, 'rev', 'lead');
}
const targets = (release_id) => db.q('select * from public.sw_targets where release_id = $1 order by group_no, name', [release_id]);

test('XT12: a file changed after its assessment cannot be installed until it is assessed again', async () => {
  await switchOn('EX06', { products: ['AquaFlow'] });
  await refused('lead', 'software.product', { name: 'Other tool', purpose: 'Something', lead_id: P.lead, support_id: P.op, data_classes: 'None', environments: 'Windows' }, 'policy_hold');
  product = (await db.as('lead').ok('software.product', { name: 'AquaFlow', purpose: 'Fountain layouts', lead_id: P.lead, support_id: P.op, alternate_id: P.pm, data_classes: 'Project files', environments: 'Windows', components: ['Layout', 'Hydraulics'] })).product_id;
  first = await build('1.0.0', A1);
  const r1 = await prepare(first, [{ name: 'Test desk', group_no: '1' }]);
  await refused('dev', 'software.submit', { release_id: r1 }, 'policy_hold', /check has not passed/);
  await refused('rev', 'software.verify', { release_id: r1, artifact: A2, ...points, note: 'x', document_id: await paper('rev', 'Record') }, 'policy_hold', /not the file/);
  await approve(r1, A1);
  await db.as('it').ok('software.deploy', { target_id: (await targets(r1))[0].id, outcome: 'succeeded', version: '1.0.0', report: 'Opened', artifact: A1 });

  second = await build('1.1.0', A2, { rollback_id: first });
  const r2 = await prepare(second, [{ name: 'Desk 01', group_no: '1' }]);
  await approve(r2, A2);
  await db.as('dev').ok('software.artifact', { build_id: second, artifact: A3, reason: 'Signed again' });
  assert.equal(await db.val('select state from public.sw_releases where id = $1', [r2]), 'reassess');
  for (const artifact of [A2, A3]) await refused('it', 'software.deploy', { target_id: (await targets(r2))[0].id, outcome: 'succeeded', version: '1.1.0', report: 'Opened', artifact }, 'policy_hold');
  assert.equal((await db.as('lead').rpc('get_product_release', [r2])).artifact_same, false);
});

let pilot;
test('XT13: eight installed, one failed, one pending is 8 of 10 completed and 8 of 9 attempted', async () => {
  pilot = await prepare(second, [...Array(10)].map((_, i) => ({ name: `Office ${String(i).padStart(2, '0')}`, group_no: i < 9 ? '1' : '2' })));
  await approve(pilot, A3);
  const t = await targets(pilot);
  const put = (x, o = {}) => db.as('it').cmd('software.deploy', { target_id: x.id, outcome: 'succeeded', version: '1.1.0', report: 'Opened the sample', artifact: A3, ...o });
  assert.equal((await put(t[9])).code, 'policy_hold', 'the second group is not open');
  for (const x of t.slice(0, 8)) assert.equal((await put(x)).ok, true);
  assert.equal((await put(t[8], { outcome: 'failed', report: 'The installer stopped' })).ok, true);
  const v = (await db.as('lead').rpc('get_product_release', [pilot])).figures;
  assert.deepEqual([v.planned, v.succeeded, v.failed, v.pending, v.attempted], [10, 8, 1, 1, 9]);
  assert.equal((await put(t[0])).code, 'duplicate');
});

test('XT15: work that no longer opens pauses the release; the earlier build is restored with the files checked, and nothing is erased', async () => {
  const t = await targets(pilot);
  assert.equal((await db.as('it').cmd('software.deploy', { target_id: t[8].id, outcome: 'failed', report: 'Saved work does not open', artifact: A3, blocks_reopening: true })).ok, true);
  assert.equal(await db.val('select state from public.sw_releases where id = $1', [pilot]), 'paused');
  await refused('lead', 'software.group', { release_id: pilot, decision: 'resume', reason: 'Try again' }, 'policy_hold', /Restore the earlier build/);
  await db.as('it').ok('software.recover', { target_id: t[8].id, build_id: first, files_kept: true, reopened: true, opened_file: 'Lakeside.aqf', confirmed_by: 'Office manager', note: 'Opened and printed' });
  const x = await db.as('lead').rpc('get_product_release', [pilot]);
  assert.equal(x.figures.blocking, 0); assert.equal(x.targets.find((y) => y.id === t[8].id).attempts.length, 2);
  await db.as('lead').ok('software.group', { release_id: pilot, decision: 'resume', reason: 'Fault understood' });
  await db.as('lead').ok('software.group', { release_id: pilot, decision: 'expand', reason: 'Eight of nine work' });
});

let customer, incident;
test('XT14: the last seat goes to one person, the same request again uses none, and customers stay apart', async () => {
  await switchOn('EX07', { products: ['AquaFlow'] });
  const plan = await db.as('op').ok('customer.plan', { product_id: product, name: 'Team', basis: 'subscription', price: 1200, currency: 'ETB', grace_days: 5, upgrade: 'At any time', cancellation: 'End of the period', support: 'Working days', effective_from: day(-1) });
  await db.decideAll(plan.request_id, 'burook');
  const customers = [];
  for (const [name, who] of [['Blue Water Design', 'op'], ['Garden Studio', 'eng2']]) {
    const c = await db.as(who).ok('customer.save', { name, agreement_ref: `AG-${who}`, contacts: [{ name: 'Office manager', role: 'Buyer', route: 'Phone' }], owner_id: P[who], assigned: [], starts_on: day(-1), ends_on: day(300) });
    await refused(who, 'customer.verify', { customer_id: c.customer_id, note: 'Own' }, 'forbidden');
    await db.as('burook').ok('customer.verify', { customer_id: c.customer_id, note: 'Register entry seen' });
    customers.push(c.customer_id);
  }
  [customer] = customers;
  const e = await db.as('op').ok('customer.entitle', { customer_id: customer, plan_id: plan.plan_id, seats: 10, starts_on: day(0), ends_on: day(200) });
  await db.decideAll(e.request_id, 'lead');
  for (let i = 0; i < 9; i++) await db.as('op').ok('customer.seat', { entitlement_id: e.entitlement_id, holder: `Person ${i}` });
  const both = await Promise.all(['Hana', 'Dawit'].map((holder) => db.as('op').ok('customer.seat', { entitlement_id: e.entitlement_id, holder })));
  assert.deepEqual(both.map((x) => x.state).sort(), ['active', 'pending']);
  const winner = both[0].state === 'active' ? 'Hana' : 'Dawit';
  assert.equal((await db.as('op').ok('customer.seat', { entitlement_id: e.entitlement_id, holder: ` ${winner.toUpperCase()} ` })).repeated, true);
  assert.equal((await db.as('op').rpc('get_customer', [customer])).entitlements[0].used, 10);
  assert.equal(await db.as('eng2').rpc('get_customer', [customer]), null);
  assert.equal(await db.as('dev').rpc('get_customer', [customer]), null);

  const i = await db.as('op').ok('customer.incident', { product_id: product, release_id: pilot, version: '1.1.0', title: 'Saved work does not open', impact: 'One office waits', major: true, started_at: ago(30), workaround: 'Use 1.0.0', owner_id: P.op });
  incident = i.incident_id;
  const r = await db.as('op').ok('customer.report', { incident_id: incident, customer_id: customer, reporter: 'Office manager', channel: 'Phone', summary: 'Cannot open the plan', next_response_at: ahead(120) });
  await refused('lead', 'software.group', { release_id: pilot, decision: 'expand', reason: 'Go on' }, null);
  await db.as('op').ok('customer.incident', { incident_id: incident, step: 'fixed', correction: 'Restored' });
  await refused('lead', 'customer.incident', { incident_id: incident, step: 'close' }, 'policy_hold', /have not confirmed/);
  await db.as('op').ok('customer.report', { report_id: r.report_id, body: 'They opened it', recovered: true });
  await db.as('lead').ok('customer.incident', { incident_id: incident, step: 'close' });
  const seen = await db.as('eng2').rpc('get_product_incident', [incident]);
  assert.ok(!JSON.stringify(seen).includes('Cannot open the plan'), 'another customer owner never reads the report');
});

test('XT14 billing: an invoice is recorded by accounts, compared by finance, and never paid twice', async () => {
  await db.q('update public.cu_customers set assigned = array[$1::uuid] where id = $2', [P.acc, customer]);
  const b = await db.as('acc').ok('customer.bill', { customer_id: customer, invoice_ref: 'INV-1', period: 'Year 1', quantity: 10, currency: 'ETB', amount: 12000, due_on: day(10), due_basis: 'Agreement' });
  await refused('acc', 'customer.bill', { customer_id: customer, invoice_ref: 'INV-1', period: 'Year 1', quantity: 10, currency: 'ETB', amount: 12000, due_on: day(10), due_basis: 'Agreement' }, 'duplicate');
  await refused('acc', 'customer.bill', { billing_id: b.billing_id }, 'forbidden');
  await db.as('samuel').ok('customer.bill', { billing_id: b.billing_id });
  await db.as('acc').ok('customer.bill', { billing_id: b.billing_id, received: 12000, received_on: day(0), reference: 'BANK-1' });
  await refused('acc', 'customer.bill', { billing_id: b.billing_id, received: 1, received_on: day(0), reference: 'BANK-2' }, 'invalid_input');
});

let organizer;
async function event(o = {}, publish = true) {
  const e = await db.as('op').ok('booking.event', { organizer_id: organizer, title: `Water day ${randomUUID().slice(0, 4)}`, place: 'Lakeside hall', time_zone: 'Africa/Addis_Ababa', opens_at: ago(600), closes_at: ahead(600), criteria: 'Everybody', cancellation: 'Until the day before', reentry: 'not_allowed', sessions: [{ name: 'Morning', starts_at: ahead(700), ends_at: ahead(800), capacity: '100' }], ...o });
  const p = publish ? await db.as('op').ok('booking.publish', { event_id: e.event_id }) : {};
  if (p.request_id) await db.decideAll(p.request_id, 'burook');
  return { id: e.event_id, session: await db.val('select id from public.ev_sessions where event_id = $1 limit 1', [e.event_id]) };
}
let mainEvent;
test('XT16: with 92 confirmed and 5 held of 100, two places are given in full, one stays, and nobody gets part of a request', async () => {
  await switchOn('EX08');
  const o = await db.as('lead').ok('booking.organizer', { name: 'Lake Events', contact: 'Front desk', support_id: P.lead, operators: [P.op] });
  organizer = o.organizer_id;
  await refused('lead', 'booking.organizer', { step: 'verify', organizer_id: organizer, note: 'Own' }, 'forbidden');
  await db.as('burook').ok('booking.organizer', { step: 'verify', organizer_id: organizer, note: 'Licence seen' });
  const e = mainEvent = await event();
  const hold = (key, participant, places) => db.as('op').cmd('booking.hold', { session_id: e.session, request_key: key, participant, places });
  const a = await hold('k1', 'School group', 92); await db.as('op').ok('booking.confirm', { booking_id: a.booking_id });
  await hold('k2', 'Family', 5);
  const two = await hold('k3', 'Couple', 2);
  assert.equal(two.ok, true); assert.equal(two.left, 1);
  const no = await hold('k4', 'Another couple', 2);
  assert.equal(no.code, 'policy_hold'); assert.match(no.message, /Only 1 place is left/);
  assert.equal(await db.val(`select count(*)::int from public.ev_bookings where request_key = 'k4'`), 0);
  const again = await hold('k3', 'Couple', 2);
  assert.equal(again.repeated, true); assert.equal(again.booking_id, two.booking_id);
  assert.equal(await db.val('select app.ev_used($1)', [e.session]), 99);
});

test('XT17: a payment after the hold ran out never creates a place, and a second entry shows the first', async () => {
  const e = await event({ paid: true, price: 500, currency: 'ETB', sessions: [{ name: 'Only', starts_at: ahead(700), ends_at: ahead(800), capacity: '2' }] });
  const hold = async (key, participant, places) => (await db.as('op').ok('booking.hold', { session_id: e.session, request_key: key, participant, places })).booking_id;
  const late = await hold('p1', 'Late payer', 1);
  await db.q(`update public.ev_bookings set hold_until = now() - interval '1 minute' where id = $1`, [late]);
  const quick = await hold('p2', 'Quick pair', 2);
  const paid = await db.as('op').ok('booking.confirm', { booking_id: quick, payment_ref: 'T-2', paid_amount: 1000 });
  const r = await db.as('op').ok('booking.confirm', { booking_id: late, payment_ref: 'T-1', paid_amount: 500 });
  assert.equal(r.state, 'review');
  assert.equal(await db.val('select app.ev_used($1)', [e.session]), 2);
  await refused('op', 'booking.settle', { exception_id: r.exception_id, outcome: 'accept', resolution: 'x' }, 'not_found');
  await refused('lead', 'booking.settle', { exception_id: r.exception_id, outcome: 'accept', resolution: 'Let them in' }, 'policy_hold', /above the capacity/);
  await db.as('lead').ok('booking.settle', { exception_id: r.exception_id, outcome: 'decline', resolution: 'Finance returns the money' });
  const enter = () => db.as('op').ok('booking.enter', { event_id: e.id, session_id: e.session, registration: paid.registrations[0], entrance: 'Main door' });
  const one = await enter(), two = await enter();
  assert.equal(one.outcome, 'first'); assert.equal(two.outcome, 'repeat'); assert.equal(two.first_at, one.first_at);
});

test('XT23: another organizer finds no attendee, preview, count or export; the office sees totals only', async () => {
  const o = await db.as('lead').ok('booking.organizer', { name: 'Garden Events', contact: 'Office', support_id: P.pm, operators: [P.eng2] });
  await db.as('burook').ok('booking.organizer', { step: 'verify', organizer_id: o.organizer_id, note: 'Seen' });
  assert.equal(await db.as('eng2').rpc('get_event', [mainEvent.id]), null);
  assert.equal((await db.as('eng2').rpc('events_home')).events.length, 0);
  assert.ok(!JSON.stringify(await db.as('eng2').rpc('search', { p_q: 'School group' })).includes('School group'));
  assert.equal((await db.as('eng2').q('select count(*)::int n from public.ev_bookings').catch((e) => { assert.match(e.message, /permission denied/); return [{ n: 0 }]; }))[0].n, 0);
  await refused('eng2', 'booking.hold', { session_id: mainEvent.session, request_key: 'z', participant: 'z', places: 1 }, 'not_found');
  const office = await db.as('burook').rpc('get_event', [mainEvent.id]);
  assert.equal(office.bookings, null); assert.equal(office.totals.confirmed, 92);
});

let rule, seller;
const accounts = {};
async function lot(o = {}, who = 'op') {
  const l = await db.as(who).ok('bidding.listing', { seller_id: seller, rule_id: rule, title: 'Used pump', description: 'One pump', ownership: 'Owner papers seen', location: 'Main store', quantity: 1, unit: 'piece', condition: 'Used', uncertain: 'Motor hours', inspection: 'By appointment', currency: 'ETB', eligibility: 'Checked accounts', opens_at: ago(600), closes_at: ahead(60), reviewer_id: P.rev, ...o });
  await refused(who, 'bidding.publish', { listing_id: l.listing_id }, 'forbidden');
  await db.as('lead').ok('bidding.publish', { listing_id: l.listing_id });
  return l.listing_id;
}
const bidAt = (listing, account, amount, key, at) => db.one('select * from app.bd_receive($1, $2, $3, $4, $5, 1, $6)', [P.op, listing, accounts[account], amount, key, at]);
test('XT18: 120,000 at 16:55 leads over the same offer at 16:58, and 125,000 at 17:00 is late', async () => {
  await switchOn('EX09');
  const r = await db.as('lead').ok('bidding.rules', { name: 'Open lot', direction: 'highest', tie_rule: 'earliest', second_rule: 'receipt', withdrawal: 'until_close', fees: 'None', disputes: 'To the reviewer within five days' });
  await db.decideAll(r.request_id, 'burook'); rule = r.rule_id;
  for (const [key, name, o] of [['co', 'Luxurycon', { is_company: true, people: [P.plan] }], ['a', 'Bidder One', {}], ['b', 'Bidder Two', {}], ['c', 'Bidder Three', {}], ['s', 'Pump Owner', {}]]) {
    accounts[key] = (await db.as('op').ok('bidding.account', { name, contact: 'On file', ...o })).account_id;
    await db.as('lead').ok('bidding.account', { account_id: accounts[key], state: 'active', note: 'Papers seen' });
  }
  seller = accounts.s;
  const id = await lot();
  const close = new Date(Math.floor(Date.now() / 60000) * 60000);
  const at = (m) => new Date(close.getTime() - m * 60000).toISOString();
  await db.q('update public.bd_listings set closes_at = $2 where id = $1', [id, close.toISOString()]);
  const states = [await bidAt(id, 'a', 120000, 'x1', at(5)), await bidAt(id, 'b', 120000, 'x2', at(2)), await bidAt(id, 'c', 125000, 'x3', at(0))].map((b) => b.state);
  assert.deepEqual(states, ['valid', 'valid', 'rejected']);
  const z = await db.as('lead').ok('bidding.close', { listing_id: id });
  await refused('lead', 'bidding.award', { result_id: z.result_id, outcome: 'confirm', note: 'x' }, 'forbidden');
  await db.as('rev').ok('bidding.award', { result_id: z.result_id, outcome: 'confirm', note: 'First of two equal offers' });
  assert.equal((await db.as('rev').rpc('get_listing', [id])).results[0].winner.account, 'Bidder One');
  const twice = await db.as('rev').ok('bidding.award', { result_id: z.result_id, outcome: 'confirm', note: 'again' });
  assert.equal(twice.repeated, true);
  assert.equal((await db.as('lead').rpc('growth_home')).functions.find((x) => x.code === 'EX09').mode, 'stopped');
  await db.as('burook').ok('growth.restart', { record_id: await db.val(`select id from public.ex_records where code = 'EX09'`), settled: 'A double click' });
});

test('XT19: a Luxurycon result is not a purchase, and offers never appear to others or in the search', async () => {
  const id = await lot();
  const mine = await db.as('plan').ok('bidding.offer', { listing_id: id, account_id: accounts.co, amount: 98765, request_key: 'lx', revision: 1 });
  assert.equal(mine.state, 'valid');
  const other = await db.as('lead').rpc('get_listing', [id]);
  assert.ok(!JSON.stringify(other).includes('98765'), 'no amount before the end');
  assert.ok(!JSON.stringify(await db.as('lead').rpc('search', { p_q: '98765' })).includes('LC-BID'));
  await db.q('update public.bd_listings set closes_at = now() where id = $1', [id]);
  const z = await db.as('lead').ok('bidding.close', { listing_id: id });
  const w = await db.as('rev').ok('bidding.award', { result_id: z.result_id, outcome: 'confirm', note: 'Only offer' });
  await refused('lead', 'bidding.fulfil', { fulfilment_id: w.fulfilment_id, delivered_on: day(0), inspected_on: day(0), inspection: 'Runs', paid_on: day(0), payment_ref: 'T-9', close: true }, 'policy_hold', /not a purchase/);
  const own = await lot({ reviewer_id: P.eng, title: 'Second pump' });
  await db.q('update public.bd_accounts set people = array_append(people, $1) where id = $2', [P.eng, accounts.co]);
  await db.as('plan').ok('bidding.offer', { listing_id: own, account_id: accounts.co, amount: 5, request_key: 'q', revision: 1 });
  await db.q('update public.bd_listings set closes_at = now() where id = $1', [own]);
  const y = await db.as('lead').ok('bidding.close', { listing_id: own });
  await refused('eng', 'bidding.award', { result_id: y.result_id, outcome: 'confirm', note: 'Ours' }, 'forbidden', /own offer/);
});

test('XT20: the first confirmed hold of T1-1203 blocks the next, and money that arrives late never takes the unit back', async () => {
  await switchOn('EX10');
  const drawing = await paper('eng', 'Floor plan 12', A.id);
  const u = (await db.as('pm').ok('estate.unit', { project_id: A.id, building: 'T1', floor: '12', code: '1203', area: 88, area_basis: 'Net, plan revision', drawing_id: drawing })).unit_id;
  await db.as('burook').ok('estate.offer', { unit_id: u, available: true, reason: 'Released for sale' });
  const ask = (purchaser, ends_at = ahead(600)) => db.as('pm').ok('estate.hold', { unit_id: u, purchaser, terms: 'Seven days', ends_at, manager_id: P.burook });
  const h1 = await ask('First family'), h2 = await ask('Second family');
  await db.decideAll(h1.request_id, 'burook');
  const second = await db.decideAll(h2.request_id, 'burook').then(() => null, (e) => e);
  assert.ok(second, 'the second hold is not confirmed'); assert.match(String(second.message), /first|already|held/i);
  const y = await db.as('acc').ok('estate.payment', { hold_id: h1.hold_id, title: 'Deposit', due_event: 'Reservation', due_on: day(1), amount: 100000, currency: 'ETB' });
  await db.q(`update public.es_holds set starts_at = now() - interval '1 hour', ends_at = now() - interval '1 minute' where id = $1`, [h1.hold_id]);
  const h3 = await ask('Third family'); await db.decideAll(h3.request_id, 'burook');
  const agreement = await paper('burook', 'Signed agreement', A.id);
  await db.as('burook').ok('estate.settle', { hold_id: h3.hold_id, outcome: 'allocate', agreement_ref: 'SA-3', document_id: agreement, reason: 'Signed' });
  const late = await db.as('acc').ok('estate.payment', { payment_id: y.payment_id, receipt_ref: 'R-1', received_on: day(0), received: 100000 });
  assert.equal(late.state, 'review');
  const v = await db.as('burook').rpc('get_estate_unit', [u]);
  assert.equal(v.sale_state, 'allocated'); assert.equal(v.build_state, 'proposed', 'money and construction are two histories');
  assert.equal(v.holds.find((h) => h.state === 'allocated').purchaser, 'Third family');
  assert.equal(await db.val('select count(*)::int from public.es_units where id = $1 and code = $2', [u, '1203']), 1);
  await db.as('pm').ok('estate.unit', { unit_id: u, building: 'T1', floor: '12', code: '1203', label: 'Lake view', area: 88, area_basis: 'Net, plan revision', drawing_id: drawing, reason: 'New label' });
  assert.equal(await db.val('select ref from public.es_units where id = $1', [u]), v.ref);
});

test('XT21: one replaced component opens only its own checks again; the milestone counts once; an old incident finds the old setup', async () => {
  await switchOn('EX11');
  await db.grantRole('rev', { role: 'REV', scope_type: 'project', project_id: A.id });
  const [wp1, wp2] = A.packages;
  await refused('pm', 'space.zone', { project_id: A.id, name: 'Wrong', package_id: wp1 }, 'policy_hold');
  const z = (await db.as('pm').ok('space.zone', { project_id: A.id, name: 'Show room', package_id: wp2 })).zone_id;
  await refused('pm', 'space.interface', { zone_id: z, title: 'x', from_package_id: wp1, to_package_id: wp2, required: 'x', giver_id: P.eng, receiver_id: P.eng2, due_on: day(3) }, 'invalid_input', /access to this project/);
  const i = (await db.as('pm').ok('space.interface', { zone_id: z, title: 'Power point', from_package_id: wp1, to_package_id: wp2, required: 'Tested supply', giver_id: P.eng, receiver_id: P.pm, due_on: day(3) })).interface_id;
  await db.as('eng').ok('space.interface', { interface_id: i, step: 'submit', document_id: await paper('eng', 'Supply test', A.id) });
  await refused('eng', 'space.interface', { interface_id: i, step: 'verify', answer: 'Fine' }, 'forbidden');
  await db.as('pm').ok('space.interface', { interface_id: i, step: 'verify', answer: 'Measured' });
  const drawing = await paper('eng', 'Room drawing', A.id);
  const setup = { place: 'Wall 1', equipment_ref: 'Player S1', drawing_id: drawing, software_ref: 'Scene 4', setting_ref: 'Set A', rollback_ref: 'Set 0', owner_id: P.op };
  const c1 = (await db.as('pm').ok('space.config', { zone_id: z, ...setup, reason: 'First installation', checks: [{ title: 'Picture', basis: 'equipment', reviewer_id: P.rev }, { title: 'Sound level', basis: 'setting', reviewer_id: P.rev }] })).config_id;
  for (const k of await db.q('select id from public.sp_checks where config_id = $1', [c1])) await db.as('rev').ok('space.check', { check_id: k.id, result: 'pass', note: 'Good', document_id: await paper('rev', 'Check record', A.id) });
  const before = new Date().toISOString();
  await new Promise((r) => setTimeout(r, 20));
  const c2 = await db.as('pm').ok('space.config', { config_id: c1, ...setup, equipment_ref: 'Player S2', reason: 'S1 failed', rationale: 'The sound was not touched' });
  assert.deepEqual(c2.changed, ['equipment']);
  const checks = await db.q('select title, state, rationale, kept_from_id from public.sp_checks where config_id = $1 order by title', [c2.config_id]);
  assert.deepEqual(checks.map((k) => [k.title, k.state]), [['Picture', 'open'], ['Sound level', 'kept']]);
  assert.ok(checks[1].rationale && checks[1].kept_from_id);
  const accept = { zone_id: z, note: 'Everything works together', document_id: await paper('rev', 'Integrated test', A.id) };
  await refused('rev', 'space.accept', accept, 'policy_hold', /Wall 1 is not verified/);
  await db.as('rev').ok('space.check', { check_id: await db.val(`select id from public.sp_checks where config_id = $1 and state = 'open'`, [c2.config_id]), result: 'pass', note: 'Good', document_id: await paper('rev', 'Check record', A.id) });
  await db.as('rev').ok('space.accept', accept);
  assert.equal((await db.as('rev').ok('space.accept', accept)).repeated, true);
  assert.equal(await db.val(`select count(*)::int from public.events where action = 'PROGRESS.ACCEPT' and details ->> 'zone' is not null`), 1);
  assert.equal(Number(await db.val('select accepted_fraction from public.work_packages where id = $1', [wp2])), 1);
  const old = await db.as('pm').rpc('get_space', { p_id: z, p_at: before });
  assert.equal(old.configs.length, 1); assert.equal(old.configs[0].equipment_ref, 'Player S1');
});

test('XT22: removing one person ends their access to one function and leaves the other functions alone', async () => {
  const id = await db.val(`select id from public.ex_records where code = 'EX11'`);
  await db.as('burook').ok('growth.stop', { record_id: id, reason: 'The trial ends' });
  const now = Object.fromEntries((await db.as('lead').rpc('growth_home')).functions.map((x) => [x.code, x.mode]));
  assert.equal(now.EX11, 'stopped'); assert.equal(now.EX10, 'on'); assert.equal(now.EX06, 'on');
  assert.equal((await db.as('out').rpc('growth_mine')).products, false);
  assert.ok(await db.val('select count(*)::int from public.sp_configs') > 0, 'the records stay');
});

test('Every form of the volume opens its own real page', async () => {
  const rows = await db.q(`select id, entry_mode, native_path from public.form_definitions where id like 'X%' order by id`);
  assert.equal(rows.length, 14);
  for (const r of rows) { assert.equal(r.entry_mode, 'native'); assert.equal(r.native_path, `/growth/templates/${r.id}`); }
});
