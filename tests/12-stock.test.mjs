// Volume 08: inventory, warehouse and assets. The I numbers are the acceptance tests of page 20;
// the three worked cases of pages 18 and 19 are checked with their expected quantities.
// Payloads have the shapes the screens send: `lines` fields are arrays, `rows` fields are arrays of objects.
import { test, before, after, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { createDb } from './helpers/db.mjs';
import * as f from './helpers/flows.mjs';

let db, A, B, P, store, siteA, siteB;
const day = f.dayIn;
const hoursAgo = (n) => new Date(Date.now() - n * 3600000).toISOString();

before(async () => {
  db = await createDb();
  await f.cast(db);
  await db.addPerson('pm2', 'Abel Worku', { division: 'EMH' });
  await db.addPerson('eng2', 'Ruth Haile', { division: 'EMH', roles: [{ role: 'ENG' }] });
  await db.addPerson('keep', 'Yonas Desta', { division: 'EMH', roles: [{ role: 'STORE' }] });
  await db.addPerson('keep2', 'Sara Mulu', { division: 'EMH', roles: [{ role: 'STORE' }] });
  await db.addPerson('acc', 'Bethel Assefa', { division: 'AIT', roles: [{ role: 'ACC' }] });
  P = Object.fromEntries(Object.entries(db.people).map(([k, v]) => [k, v.id]));
  A = await f.executingProject(db, { name: 'Lakeside fountain', client: 'Lakeside Hotels', packages: [{ code: 'WP1', name: 'Nozzles', weight: 100, measurement: 'quantity', unit: 'nozzle', baseline_quantity: 60 }] });
  B = await f.executingProject(db, { name: 'Airport screen', client: 'Airport Group', by: 'pm2', pm: 'pm2', packages: [{ code: 'WP1', name: 'Screens', weight: 100, measurement: 'milestone' }] });
  const place = async (name, kind, project_id, custodian = 'keep', backup = 'keep2') => (await db.as('burook').ok('stock.place', { name, kind, project_id, custodian_id: P[custodian], backup_id: P[backup] })).location_id;
  store = await place('Main store', 'store', null);
  siteA = await place('Lakeside site store', 'site', A.id);
  siteB = await place('Airport site store', 'site', B.id, 'keep2', 'keep');
});
// the ledger and the balances agree after every single test
afterEach(async () => { assert.deepEqual(await db.q('select * from app.stock_integrity()'), []); });
after(async () => { await db?.close(); });

async function refused(who, op, payload, code, re) {
  const r = await db.as(who).cmd(op, payload);
  assert.equal(r.ok, false, `${op} should be refused for ${who}`);
  if (code) assert.equal(r.code, code, `${op}: ${r.code} ${r.message}`);
  if (re) assert.match(r.message, re);
  return r;
}
const paper = async (who, title, project = null, cls = project ? 'FILE.A36' : 'FILE.C06') => (await db.addDocument(who, { title, class_code: cls, project_id: project })).document_id;
async function item(name, o = {}) {
  const r = await db.as('keep').ok('item.save', { name, category: 'component', tracking: 'quantity', unit: 'piece', model: `${name} M1`, specification: `${name} to the data sheet`, technical: true, aliases: [], parts: [], ...o });
  const s = await db.as('keep').ok('item.submit', { item_id: r.item_id, difference: o.difference });
  await db.decideAll(s.request_id, 'rev');
  assert.equal(await db.val('select state from public.stock_items where id = $1', [r.item_id]), 'active');
  return r.item_id;
}
const supply = async (item_id, quantity, o = {}) => (await db.as('keep').ok('supply.save', { item_id, quantity, supplier: 'Aqua Trade', order_reference: 'PO-114', buyer_id: P.eng2, location_id: store, expected_on: day(3), ...o })).supply_id;
const receive = (supply_id, quantity, o = {}, who = 'keep') => db.as(who).ok('supply.receive', { supply_id, quantity, serials: [], ...o });
async function assess(batch_id, accepted, held = 0, rejected = 0, o = {}) {
  return db.as('eng').ok('stock.assess', { batch_id, location_id: store, accepted, held, rejected, note: held + rejected ? 'Seal damaged' : null, document_id: await paper('eng', 'Inspection record'), ...o });
}
/** Accepted stock of one item, through a real delivery. */
async function stocked(name, quantity, { itemOpts = {}, location_id = store, project_id, ...o } = {}) {
  const item_id = await item(name, itemOpts);
  const s = await supply(item_id, quantity, { location_id, project_id });
  const r = await receive(s, quantity, o);
  for (const b of r.batch_ids) await assess(b, itemOpts.tracking === 'serial' ? 1 : quantity, 0, 0, { location_id });
  return { item_id, supply_id: s, batch_ids: r.batch_ids, batch_id: r.batch_ids[0] };
}
const bal = async (batch, status, loc = null) => Number(await db.val(`select coalesce(sum(quantity), 0) from public.stock_balances where batch_id = $1 and status = $2 and ($3::uuid is null or location_id = $3)`, [batch, status, loc]));
const free = async (item_id, loc = store) => Number(await db.val('select app.stock_free($1, $2)', [item_id, loc]));
const totals = async (id) => db.val('select app.supply_totals(s) from public.stock_supplies s where id = $1', [id]);
const demand = async (project_id, item_id, quantity, o = {}, who = 'pm') => (await db.as(who).ok('demand.save', { project_id, item_id, quantity, intended_use: 'Basin works', needed_on: day(5), ...o })).demand_id;
async function issue(batch_id, quantity, o = {}, take = true) {
  const r = await db.as('keep').ok('issue.send', { location_id: store, batch_id, quantity, purpose: 'loan', holder_id: P.eng, due_on: day(4), ...o });
  if (take) await db.as(Object.keys(P).find((k) => P[k] === (o.holder_id ?? P.eng))).ok('issue.receive', { issue_id: r.issue_id, quantity });
  return r.issue_id;
}
async function giveBack(issue_id, quantity, accept = {}, who = 'eng') {
  const r = await db.as(who).ok('issue.return', { issue_id, quantity });
  return db.as('keep').cmd('issue.accept', { closing_id: r.closing_id, good: quantity, poor: 0, missing_parts: [], ...accept });
}
async function count(kind, o = {}) {
  const c = await db.as('burook').ok('count.create', { kind, name: 'Count', cutoff_at: hoursAgo(5), due_on: day(2), owner_id: P.keep, reviewer_id: P.rev, ...o });
  const zone = async (location_id, counter = 'keep2', name = 'Shelf A') => (await db.as('keep').ok('count.zone', { count_id: c.count_id, location_id, name, counter_id: P[counter] })).zone_id;
  return { id: c.count_id, zone };
}

test('S01: a new item is checked by a reviewer, and a duplicate needs a stated difference', async () => {
  const r = await db.as('keep').ok('item.save', { name: 'Fog nozzle', category: 'component', tracking: 'quantity', unit: 'piece', model: 'FN-8', specification: '8 mm', aliases: ['Mist nozzle'], parts: [] });
  const s = await db.as('keep').ok('item.submit', { item_id: r.item_id });
  const [g] = await db.gates(s.request_id);
  assert.equal((await db.decide(g.id, 'keep')).ok, false, 'the submitter cannot approve the item');
  await db.decideAll(s.request_id, 'rev');
  const two = await db.as('eng').ok('item.save', { name: 'mist  nozzle', category: 'component', tracking: 'quantity', unit: 'piece', model: 'X1', specification: '8 mm', aliases: [], parts: [] });
  assert.equal(two.similar.length, 1);
  await refused('eng', 'item.submit', { item_id: two.item_id }, 'duplicate', /Fog nozzle/);
  await db.as('eng').ok('item.submit', { item_id: two.item_id, difference: 'Brass body instead of steel' });
  await refused('emp', 'item.save', { name: 'x', category: 'component', tracking: 'quantity', unit: 'piece' }, 'forbidden');
});

test('Case 1, I01 and I22: a welding machine without an invoice is one unit with no cost; the invoice later changes only the value', async () => {
  const w = await item('Welding machine', { category: 'tool', tracking: 'serial', technical: true });
  const c = await count('opening');
  const z = await c.zone(store);
  await refused('keep2', 'count.line', { zone_id: z, item_id: w, quantity: null, condition: 'serviceable', owner_kind: 'company' }, 'missing_fields', /not a zero/);
  await refused('keep2', 'count.line', { zone_id: z, item_id: w, quantity: 1, condition: 'serviceable', owner_kind: 'company' }, 'missing_fields', /serial/);
  await refused('keep', 'count.line', { zone_id: z, item_id: w, quantity: 1, serial: 'W-77', condition: 'serviceable', owner_kind: 'company' }, 'forbidden');
  await db.as('keep2').ok('count.line', { zone_id: z, item_id: w, quantity: 1, serial: 'W-77', condition: 'serviceable', owner_kind: 'company', document_id: await paper('keep2', 'Nameplate photo') });
  await db.as('keep2').ok('count.declare', { zone_id: z, state: 'counted' });
  const id = randomUUID();
  const s = await db.as('keep').ok('count.submit', { count_id: c.id }, id);
  const again = await db.as('keep').ok('count.submit', { count_id: c.id }, id);
  assert.equal(again.request_id, s.request_id);
  await refused('keep', 'count.submit', { count_id: c.id }, 'duplicate');
  assert.deepEqual((await db.gates(s.request_id)).map((g) => g.requirement).sort(), ['ACC', 'REV']);
  await db.decideAll(s.request_id, 'rev', 'acc');
  await refused('keep', 'count.submit', { count_id: c.id }, 'policy_hold');                   // I04
  const units = await db.q('select * from public.stock_batches where item_id = $1', [w]);
  assert.equal(units.length, 1);
  assert.match(units[0].ref, /^LC-AST-/);
  assert.equal(units[0].commissioned_on, null);
  const u = units[0].id;
  assert.equal(await bal(u, 'quarantine', store), 1, 'an engineer confirms serviceability before release');
  let v = await db.one('select * from public.stock_valuations where batch_id = $1', [u]);
  assert.equal(v.status, 'pending'); assert.equal(v.amount, null);
  assert.ok((await db.as('acc').rpc('my_work', [])).next.some((n) => n.type === 'stock_value'), 'accounts has an open follow-up');
  await refused('acc', 'stock.value', { batch_id: u, status: 'verified', amount: 0, currency: 'ETB', basis: 'Invoice', valued_on: day(-300) }, 'invalid_input');
  await assess(u, 1, 0, 0, { bucket: 'quarantine' });
  assert.equal(await free(w), 1);
  const moves = await db.val('select count(*)::int from public.stock_moves where batch_id = $1', [u]);
  await db.as('acc').ok('stock.value', { batch_id: u, status: 'verified', amount: 85000, currency: 'etb', basis: 'Historical invoice', valued_on: day(-300), document_id: await paper('acc', 'Invoice', null) });
  v = await db.one('select * from public.stock_valuations where batch_id = $1 order by version desc limit 1', [u]);
  assert.equal(Number(v.amount), 85000); assert.equal(v.currency, 'ETB');
  assert.equal(await db.val('select count(*)::int from public.stock_moves where batch_id = $1', [u]), moves, 'no second receipt');
  // the amount is invisible outside finance and management
  assert.equal((await db.as('eng').rpc('get_stock_unit', [u])).values, null);
  assert.equal((await db.as('eng').q('select * from public.stock_valuations')).length, 0);
  assert.equal((await db.as('acc').rpc('get_stock_unit', [u])).values.length, 2);
  assert.ok(!JSON.stringify((await db.as('keep').rpc('get_stock_unit', [u]))).includes('85000'));
});

test('I02: goods with an uncertain owner are recorded and stay out of use until the title is proved', async () => {
  const pump = await item('Standby pump', { tracking: 'serial', category: 'equipment' });
  const c = await count('opening');
  const z = await c.zone(store, 'keep2', 'Yard');
  await db.as('keep2').ok('count.line', { zone_id: z, item_id: pump, quantity: 1, serial: 'SP-1', condition: 'serviceable', owner_kind: 'unknown' });
  await db.as('keep2').ok('count.declare', { zone_id: z, state: 'counted' });
  const s = await db.as('keep').ok('count.submit', { count_id: c.id });
  await db.decideAll(s.request_id, 'rev', 'acc');
  const u = await db.val('select id from public.stock_batches where item_id = $1', [pump]);
  assert.equal(await bal(u, 'quarantine'), 1); assert.equal(await free(pump), 0);
  await refused('eng', 'stock.assess', { batch_id: u, location_id: store, bucket: 'quarantine', accepted: 1, document_id: await paper('eng', 'Check') }, 'policy_hold', /owner is not known/);
  await refused('keep', 'disposal.submit', { batch_id: u, location_id: store, quantity: 1, method: 'scrap', reason: 'Old', condition: 'Rust', document_id: await paper('keep', 'Photo') }, 'policy_hold');
  await db.as('rev').ok('stock.owner', { batch_id: u, owner_kind: 'company', reason: 'Bill of sale found', document_id: await paper('rev', 'Bill of sale') });
  await assess(u, 1, 0, 0, { bucket: 'quarantine' });
  assert.equal(await free(pump), 1);
});

test('I03: 35 counted after five were issued opens at 40, and the issue is replayed once', async () => {
  const tape = await item('Sealing tape', { category: 'consumable', technical: false });
  const c = await count('opening');
  const z = await c.zone(store, 'keep2', 'Rack 3');
  const l = await db.as('keep2').ok('count.line', { zone_id: z, item_id: tape, quantity: 35, observed_at: hoursAgo(1), condition: 'serviceable', owner_kind: 'company' });
  await refused('keep2', 'count.moved', { line_id: l.line_id, direction: 'out', quantity: 5, moved_at: hoursAgo(9), holder_id: P.eng, note: 'Before the cutoff' }, 'invalid_input');
  const m = await db.as('keep2').ok('count.moved', { line_id: l.line_id, direction: 'out', quantity: 5, moved_at: hoursAgo(3), holder_id: P.eng, project_id: A.id, note: 'Urgent leak' });
  assert.equal(Number(m.at_cutoff), 40);
  await db.as('keep2').ok('count.declare', { zone_id: z, state: 'counted' });
  const s = await db.as('keep').ok('count.submit', { count_id: c.id });
  await db.decideAll(s.request_id, 'rev', 'acc');
  const b = await db.val('select id from public.stock_batches where item_id = $1', [tape]);
  const open = await db.one(`select * from public.stock_moves where batch_id = $1 and action = 'S03'`, [b]);
  assert.equal(Number(open.quantity), 40);
  assert.equal(await bal(b, 'accepted', store), 35); assert.equal(await bal(b, 'issued'), 5);
  // the same goods cannot be opened again in another count
  const c2 = await count('opening');
  const z2 = await c2.zone(store, 'keep2', 'Rack 3 again');
  await db.as('keep2').ok('count.line', { zone_id: z2, item_id: tape, quantity: 35, condition: 'serviceable', owner_kind: 'company' });
  await db.as('keep2').ok('count.declare', { zone_id: z2, state: 'counted' });
  await refused('keep', 'count.submit', { count_id: c2.id }, 'policy_hold', /already on the books/);
});

test('I05: one serial number seen at two places keeps both observations and blocks both', async () => {
  const drill = await item('Core drill', { category: 'tool', tracking: 'serial' });
  const c = await count('opening');
  const z1 = await c.zone(store, 'keep2', 'Drills'), z2 = await c.zone(siteA, 'eng', 'Container');
  await db.as('keep2').ok('count.line', { zone_id: z1, item_id: drill, quantity: 1, serial: 'CD-9', condition: 'serviceable', owner_kind: 'company' });
  const second = await db.as('eng').ok('count.line', { zone_id: z2, item_id: drill, quantity: 1, serial: 'cd-9', condition: 'serviceable', owner_kind: 'company' });
  assert.match(second.conflict, /Main store/);
  assert.equal(await db.val('select count(*)::int from public.stock_count_lines where count_id = $1 and conflict is not null', [c.id]), 2);
  await db.as('keep2').ok('count.declare', { zone_id: z1, state: 'counted' }); await db.as('eng').ok('count.declare', { zone_id: z2, state: 'counted' });
  await refused('keep', 'count.submit', { count_id: c.id }, 'policy_hold');
  const q = await db.one(`select * from public.stock_cases where kind = 'conflict' and state = 'open' and link_id = $1`, [second.line_id]);
  await refused('keep', 'case.close', { case_id: q.id, resolution: 'Typo' }, 'policy_hold');
  await db.as('rev').ok('count.exclude', { line_id: second.line_id, reason: 'The plate reads CD-8', follow_up_id: P.eng, review_on: day(2) });
  await db.as('keep').ok('case.close', { case_id: q.id, resolution: 'Second sighting misread' });
  const s = await db.as('keep').ok('count.submit', { count_id: c.id });
  assert.equal(s.lines, 1);
  await db.decideAll(s.request_id, 'rev', 'acc');
  assert.equal(await db.val('select count(*)::int from public.stock_batches where item_id = $1', [drill]), 1);
  await db.as('keep').ok('count.close', { count_id: c.id });
});

test('A zone nobody visited is not an empty zone, and a zero needs a confirmation', async () => {
  const c = await count('opening');
  const z = await c.zone(store, 'keep2', 'Loft');
  await refused('keep', 'count.close', { count_id: c.id }, 'policy_hold', /Loft/);
  await refused('keep2', 'count.declare', { zone_id: z, state: 'counted' }, 'policy_hold');
  await refused('keep2', 'count.line', { zone_id: z, description: 'Boxes', quantity: 0, condition: 'unknown' }, 'missing_fields', /found none/);
  await db.as('keep2').ok('count.declare', { zone_id: z, state: 'empty' });
  await db.as('keep').ok('count.close', { count_id: c.id });
});

test('Case 2, I06 to I10: 48 of 60 arrive, 42 accepted, 35 reserved, 6 replaced; 66 gross, 60 net, 25 free', async () => {
  const nozzle = await item('Imported nozzle');
  const s = await supply(nozzle, 60, { project_id: A.id });
  const r = await receive(s, 48);
  await refused('eng2', 'stock.assess', { batch_id: r.batch_ids[0], location_id: store, accepted: 48, document_id: await paper('eng2', 'Self check') }, 'forbidden', /You bought/);
  await refused('keep', 'stock.assess', { batch_id: r.batch_ids[0], location_id: store, accepted: 48 }, 'forbidden');
  await refused('eng', 'stock.assess', { batch_id: r.batch_ids[0], location_id: store, accepted: 42, document_id: await paper('eng', 'Check') }, 'invalid_input', /add up/);
  await assess(r.batch_ids[0], 42, 6);
  let t = await totals(s);
  assert.deepEqual([t.arrived, t.accepted, t.held, t.undelivered, t.still_needed].map(Number), [48, 42, 6, 12, 18]);
  const d = await demand(A.id, nozzle, 35);
  await db.as('keep').ok('demand.reserve', { demand_id: d, location_id: store, quantity: 35 });
  assert.equal(await free(nozzle), 7);
  // Vol 13 RT14: the figure K13 shows the same seven, without the six held units
  const k13 = await db.q(`select * from app.metric_rows('K13', app.business_date(), app.business_date()) where id = $1`, [nozzle]);
  assert.deepEqual(k13.map((x) => [Number(x.num), x.state]), [[7, 'counted']]);
  // I10: two requests for the last seven
  const d1 = await demand(A.id, nozzle, 7), d2 = await demand(B.id, nozzle, 7, {}, 'pm2');
  const both = await Promise.all([db.as('keep').cmd('demand.reserve', { demand_id: d1, location_id: store, quantity: 7 }), db.as('keep2').cmd('demand.reserve', { demand_id: d2, location_id: store, quantity: 7 })]);
  assert.equal(both.filter((x) => x.ok).length, 1);
  assert.equal(await free(nozzle), 0);
  const won = await db.one('select r.* from public.stock_reservations r where r.demand_id in ($1, $2) and open_quantity > 0', [d1, d2]);
  await refused('keep', 'demand.release', { reservation_id: won.id }, 'missing_fields');
  await db.as('keep').ok('demand.release', { reservation_id: won.id, reason: 'Exercise over' });
  await db.as('pm').ok('demand.cancel', { demand_id: d1, reason: 'Not needed' }); await db.as('pm2').ok('demand.cancel', { demand_id: d2, reason: 'Not needed' });
  // the held six fail, go back and are replaced
  await assess(r.batch_ids[0], 0, 0, 6, { bucket: 'quarantine' });
  await refused('keep', 'supply.return', { batch_id: r.batch_ids[0], location_id: store, quantity: 6, note: 'Cracked' }, 'missing_evidence');
  await db.as('keep').ok('supply.return', { batch_id: r.batch_ids[0], location_id: store, quantity: 6, note: 'Cracked', document_id: await paper('keep', 'Return note') });
  assert.equal(Number((await totals(s)).undelivered), 18, 'the supplier owes 12 missing and 6 replacements');
  await receive(s, 6, { replacement: true });
  await receive(s, 12);
  for (const b of await db.q(`select b.id, x.quantity from public.stock_batches b join public.stock_balances x on x.batch_id = b.id where b.supply_id = $1 and x.status = 'inspection' and x.quantity > 0`, [s])) await assess(b.id, Number(b.quantity));
  t = await totals(s);
  assert.deepEqual([t.arrived, t.returned, t.accepted, t.undelivered, t.still_needed].map(Number), [66, 6, 60, 0, 0]);
  assert.equal(await free(nozzle), 25);
  await refused('keep', 'supply.receive', { supply_id: s, quantity: 1, replacement: true, serials: [] }, 'invalid_input');
  // an extra unit cannot be accepted on this order
  const x = await receive(s, 1);
  await refused('eng', 'stock.assess', { batch_id: x.batch_ids[0], location_id: store, accepted: 1, document_id: await paper('eng', 'Extra') }, 'policy_hold');
  const rep = await db.val(`select app.build_project_report($1, current_date, now())`, [A.id]);
  assert.ok(rep.stock.moves.some((m) => m.item === 'Imported nozzle' && m.what === 'arrived' && Number(m.quantity) === 67));
});

test('S06: an independent custodian accepts routine supplies; management can still require an engineer', async () => {
  const gloves = await item('Work gloves', { technical: false, category: 'consumable' });
  const own = await supply(gloves, 20, { buyer_id: P.keep });
  const a = await receive(own, 20);
  await refused('keep', 'stock.assess', { batch_id: a.batch_ids[0], location_id: store, accepted: 20 }, 'forbidden', /You bought/);
  await db.as('keep2').ok('stock.assess', { batch_id: a.batch_ids[0], location_id: store, accepted: 20 });
  assert.equal(await free(gloves), 20);
  await db.q(`update public.policy_settings set value = 'true' where key = 'stock.routine_by_engineer'`);
  const b = await receive(await supply(gloves, 5), 5);
  await refused('keep2', 'stock.assess', { batch_id: b.batch_ids[0], location_id: store, accepted: 5 }, 'forbidden', /engineer/);
  await db.q(`update public.policy_settings set value = 'false' where key = 'stock.routine_by_engineer'`);
});

test('I11: an installed unit leaves the issued balance once and never the store again', async () => {
  const { batch_id, item_id } = await stocked('Basin nozzle', 10);
  const k = await issue(batch_id, 3, { purpose: 'installation', project_id: A.id, due_on: null });
  assert.equal(await bal(batch_id, 'accepted'), 7);
  // a use without a numbered position: reported by the holder, confirmed by the project owner
  const u = await db.as('eng').ok('issue.use', { issue_id: k, quantity: 2, activity: 'Fitted at N1 and N2', document_id: await paper('eng', 'Photo of N1 and N2', A.id, 'FILE.A42') });
  await refused('eng', 'issue.confirm', { closing_id: u.closing_id, outcome: 'accept' }, 'forbidden');
  await refused('eng', 'issue.return', { issue_id: k, quantity: 2 }, 'invalid_input', /Only 1/);
  await db.as('pm').ok('issue.confirm', { closing_id: u.closing_id, outcome: 'accept' });
  await refused('pm', 'issue.confirm', { closing_id: u.closing_id, outcome: 'accept' }, 'invalid_transition');
  assert.deepEqual([await bal(batch_id, 'accepted'), await bal(batch_id, 'issued'), await bal(batch_id, 'installed')], [7, 1, 2]);
  assert.equal(await free(item_id), 7);
  assert.equal((await giveBack(k, 1)).ok, true);
  assert.equal(await bal(batch_id, 'accepted'), 8);
  await db.addPerson('outsider', 'Liya Bekele', { division: 'AIT' });
  assert.equal(await db.as('outsider').rpc('get_project_stock', [A.id]), null);
  assert.ok(await db.as('keep').rpc('get_project_stock', [A.id]), 'the custodian sees the stock of the project');
  const rec = (await db.as('pm').rpc('get_project_stock', [A.id])).reconcile.find((x) => x.item === 'Basin nozzle');
  assert.equal(rec.balanced, true); assert.equal(Number(rec.installed), 2);
});

test('S09: a verified position takes the unit from the holder, and a removal gives it back', async () => {
  const { batch_id } = await stocked('Ring light', 1, { itemOpts: { tracking: 'serial', category: 'equipment' }, serials: ['RL-5'] });
  const k = await issue(batch_id, 1, { purpose: 'installation', project_id: A.id, due_on: null });
  // a released and issued drawing, as every work front needs
  const dr = await db.addDocument('eng', { title: 'Light layout', class_code: 'FILE.A22', project_id: A.id, kind: 'authored' });
  const sub = await db.as('eng').ok('document.submit', { revision_id: dr.revision_id, route: 'check', reviewer_id: P.rev, approved_use: 'installation' });
  await db.decideAll(sub.request_id, 'rev');
  const iss = await db.as('pm').ok('document.issue', { revision_id: dr.revision_id, purpose: 'installation', channel: 'Site handover', recipients: [{ person_id: P.eng, ack_required: true }] });
  await db.as('eng').ok('document.acknowledge', { recipient_id: await db.val('select id from public.document_issue_recipients where issue_id = $1', [iss.issue_id]) });
  // the position exists already; the release rules of a work front are proved in 11-engineering-quality
  const front = await db.val(`insert into public.work_fronts (ref, project_id, package_id, name, location, lead_id, state, created_by) select 'LC-WF-T1', $1, $2, 'Lights', 'East wall', $3, 'open', $3 returning id`, [A.id, A.packages[0], P.eng]);
  await db.as('pm').ok('front.save', { front_id: front, package_id: A.packages[0], name: 'Lights', location: 'East wall', lead_id: P.eng, document_ids: [dr.document_id] });
  const point = await db.val(`insert into public.install_points (project_id, package_id, front_id, code, item, state, created_by) values ($1, $2, $3, 'E1', 'Ring light', 'open', $4) returning id`, [A.id, A.packages[0], front, P.eng]);
  assert.ok((await db.as('eng').rpc('stock_choices', ['installable', A.id])).some((x) => x.value === k));
  const rec = await db.as('eng').cmd('install.record', { front_id: front, point_ids: [point], stock_issue_id: k, serials: [] });
  assert.equal(rec.ok, true, rec.message);
  assert.equal(await db.val('select serial from public.installations where stock_issue_id = $1', [k]), 'RL-5', 'the serial comes from the unit');
  await refused('eng', 'issue.return', { issue_id: k, quantity: 1 }, 'invalid_input');
  const r = await db.as('pm').cmd('install.verify', { front_id: front, point_ids: [point], outcome: 'accept' });
  assert.equal(r.ok, true, r.message);
  assert.deepEqual([await bal(batch_id, 'issued'), await bal(batch_id, 'installed')], [0, 1]);
  assert.match((await db.as('pm').rpc('get_stock_unit', [batch_id])).places[0].installed_at, /East wall, E1/);
  await db.as('pm').ok('install.remove', { point_id: point, reason: 'Flickers', removed_to: 'With the crew', condition: 'Faulty driver' });
  assert.deepEqual([await bal(batch_id, 'issued'), await bal(batch_id, 'installed')], [1, 0]);
  assert.equal((await giveBack(k, 1, { good: 0, poor: 1, note: 'Faulty driver' })).ok, true);
  assert.equal(await bal(batch_id, 'quarantine'), 1);
});

test('I12: a 100 m reel gives 32 m, 41 m, 3 m waste and a 24 m remnant that cannot serve a 25 m run', async () => {
  const { batch_id, item_id } = await stocked('Power cable', 100, { itemOpts: { tracking: 'reel', category: 'reel', unit: 'm', whole_units: false } });
  const k = await issue(batch_id, 100, { purpose: 'installation', project_id: A.id, due_on: null });
  for (const [quantity, kind, activity] of [[32, 'use', 'Run to pump 1'], [41, 'use', 'Run to pump 2'], [3, 'waste', 'Offcuts']]) {
    const u = await db.as('eng').ok('issue.use', { issue_id: k, quantity, kind, activity, note: kind === 'waste' ? 'Measured' : null, document_id: await paper('eng', activity, A.id, 'FILE.A42') });
    await db.as('pm').ok('issue.confirm', { closing_id: u.closing_id, outcome: 'accept' });
  }
  const back = await giveBack(k, 24);
  assert.equal(back.ok, true, back.message);
  assert.notEqual(back.batch_id, batch_id);
  assert.equal(await db.val('select parent_id from public.stock_batches where id = $1', [back.batch_id]), batch_id);
  assert.equal(await free(item_id), 24);
  const d = await demand(A.id, item_id, 25, { one_piece: true });
  await refused('keep', 'demand.reserve', { demand_id: d, location_id: store, batch_id: back.batch_id, quantity: 25 }, 'policy_hold', /24/);
  await refused('keep', 'demand.reserve', { demand_id: d, location_id: store, batch_id: back.batch_id, quantity: 24 }, 'invalid_input', /cannot be split/);
  const d2 = await demand(A.id, item_id, 24, { one_piece: true });
  await db.as('keep').ok('demand.reserve', { demand_id: d2, location_id: store, batch_id: back.batch_id, quantity: 24 });
});

test('Case 3, I13 and I14: five tools go to another site, four arrive, one is damaged, one is late', async () => {
  const { item_id, batch_ids } = await stocked('Torque wrench', 5, { itemOpts: { tracking: 'serial', category: 'tool' }, location_id: siteA, project_id: A.id, serials: ['T01', 'T02', 'T03', 'T04', 'T05'] });
  const lines = batch_ids.map((batch_id) => ({ batch_id, quantity: '1' }));
  const t = await db.as('keep').ok('transfer.request', { from_location_id: siteA, to_location_id: siteB, reason: 'Screen assembly', expected_on: day(0), lines });
  assert.deepEqual((await db.gates(t.request_id)).map((g) => g.requirement).sort(), ['FIN', 'PM', 'PM']);
  await refused('keep', 'transfer.send', { transfer_id: t.transfer_id, contact: 'Driver', condition: 'Good' }, 'invalid_transition', /not agreed/);
  await db.decideAll(t.request_id, 'pm', 'pm2', 'samuel', 'burook');
  assert.equal(await free(item_id, siteA), 0, 'none free after the allocation');
  await db.as('keep').ok('transfer.send', { transfer_id: t.transfer_id, contact: 'Driver', condition: 'Good' });
  const at = async (status, loc) => Number(await db.val(`select coalesce(sum(x.quantity), 0) from public.stock_balances x join public.stock_batches b on b.id = x.batch_id where b.item_id = $1 and x.status = $2 and ($3::uuid is null or x.location_id = $3)`, [item_id, status, loc ?? null]));
  assert.deepEqual([await at('accepted', siteA), await at('transit')], [0, 5]);
  const rows = await db.q('select n.id, b.serial from public.stock_transfer_lines n join public.stock_batches b on b.id = n.batch_id where n.transfer_id = $1 order by b.serial', [t.transfer_id]);
  const got = rows.map((x) => ({ line_id: x.id, good: ['T04', 'T05'].includes(x.serial) ? '' : '1', damaged: x.serial === 'T04' ? '1' : '' }));
  await refused('keep', 'transfer.receive', { transfer_id: t.transfer_id, lines: got, note: 'x' }, 'forbidden');
  const id = randomUUID();
  const r = await db.as('keep2').ok('transfer.receive', { transfer_id: t.transfer_id, lines: got, note: 'T04 handle bent' }, id);
  assert.equal(Number(r.in_transit), 1);
  const { replayed, ...same } = await db.as('keep2').ok('transfer.receive', { transfer_id: t.transfer_id, lines: got, note: 'T04 handle bent' }, id);
  assert.equal(replayed, true); assert.deepEqual(same, r);
  assert.equal((await db.as('keep2').cmd('transfer.receive', { transfer_id: t.transfer_id, lines: got, note: 'changed' }, id)).code, 'idempotency_conflict');
  await refused('keep2', 'transfer.receive', { transfer_id: t.transfer_id, lines: got, note: 'second device' }, 'stale_version');
  assert.deepEqual([await at('accepted', siteB), await at('quarantine', siteB), await at('transit')], [3, 1, 1]);
  assert.deepEqual((await db.q(`select kind from public.stock_cases where link_id = $1 and state = 'open' order by kind`, [t.transfer_id])).map((x) => x.kind), ['damage', 'missing']);
  const miss = await db.val(`select id from public.stock_cases where link_id = $1 and kind = 'missing'`, [t.transfer_id]);
  await refused('keep', 'case.close', { case_id: miss, resolution: 'Close it' }, 'policy_hold');
  await refused('keep', 'transfer.cancel', { transfer_id: t.transfer_id, reason: 'x' }, 'invalid_transition');
  const t5 = rows.find((x) => x.serial === 'T05');
  await db.as('keep2').ok('transfer.receive', { transfer_id: t.transfer_id, lines: [{ line_id: t5.id, good: '1', damaged: '' }] });
  assert.equal(await db.val('select state from public.stock_transfers where id = $1', [t.transfer_id]), 'closed');
  assert.deepEqual([await at('accepted', siteB), await at('quarantine', siteB), await at('transit')], [4, 1, 0]);
  // the damaged tool is repaired and tested; a failed test keeps it on hold
  const t4 = await db.val(`select id from public.stock_batches where serial = 'T04' and item_id = $1`, [item_id]);
  const s = await db.as('keep2').ok('service.request', { batch_id: t4, symptom: 'Handle bent' });
  await refused('keep2', 'service.send', { service_id: s.service_id, vendor: 'Tool shop', expected_on: day(2) }, 'policy_hold');
  await db.as('eng').ok('service.review', { service_id: s.service_id, review: 'repair', warranty: 'Not covered' });
  await db.as('keep2').ok('service.send', { service_id: s.service_id, vendor: 'Tool shop', expected_on: day(2) });
  assert.equal(await at('repair'), 1);
  await db.as('keep2').ok('service.back', { service_id: s.service_id, work_done: 'Handle replaced' });
  await refused('keep2', 'service.verify', { service_id: s.service_id, outcome: 'pass', test_result: 'ok' }, 'forbidden');
  await db.as('eng').ok('service.verify', { service_id: s.service_id, outcome: 'fail', test_result: 'Slips at 40 Nm' });
  assert.equal(await at('accepted', siteB), 4);
  await db.as('keep2').ok('service.back', { service_id: s.service_id, work_done: 'Ratchet replaced' });
  const done = await db.as('eng').ok('service.verify', { service_id: s.service_id, outcome: 'pass', test_result: 'Holds 60 Nm', document_id: await paper('eng', 'Torque test') });
  assert.equal(done.released, true);
  assert.equal(await at('accepted', siteB), 5);
  assert.equal(await db.val(`select state from public.stock_cases where link_id = $1 and kind = 'damage'`, [t.transfer_id]), 'closed');
});

test('A tool lost on the way leaves the books only through an approved adjustment', async () => {
  const { batch_id } = await stocked('Laser level', 1, { itemOpts: { tracking: 'serial', category: 'tool' }, serials: ['LL-1'] });
  const t = await db.as('keep').ok('transfer.request', { from_location_id: store, to_location_id: siteB, reason: 'Levelling', expected_on: day(0), lines: [{ batch_id, quantity: '1' }] });
  await db.decideAll(t.request_id, 'pm2');
  await db.as('keep').ok('transfer.send', { transfer_id: t.transfer_id, contact: 'Driver', condition: 'Good' });
  // nothing arrives; the timer escalates and asks both custodians
  await db.q(`update public.timers set fire_at = now() where subject_type = 'stock_transfer' and subject_id = $1`, [t.transfer_id]);
  await db.q(`select app.fire_timer(x) from public.timers x where x.subject_type = 'stock_transfer' and x.subject_id = $1`, [t.transfer_id]);
  assert.ok(await db.val(`select count(*)::int from public.inbox_items where subject_id = $1 and kind = 'escalation'`, [t.transfer_id]) >= 2);
  const q = await db.as('keep').ok('case.open', { batch_id, kind: 'loss', note: 'The driver has no record of it' });
  const a = await db.as('keep').ok('adjust.submit', { case_id: q.case_id, cause: 'Lost by the carrier', corrective: 'Signed handover on every trip', document_id: await paper('keep', 'Carrier statement') });
  assert.equal(Number(a.difference), -1);
  await db.decideAll(a.request_id, 'rev', 'samuel');
  assert.equal(await bal(batch_id, 'transit'), 0);
  assert.equal(await db.val('select state from public.stock_transfers where id = $1', [t.transfer_id]), 'closed');
  assert.equal(await db.val(`select to_status from public.stock_moves where batch_id = $1 order by id desc limit 1`, [batch_id]), 'lost');
});

test('S08 and S10: the holder confirms a part, the rest stays on the way, and an overdue return is visible', async () => {
  const { batch_id, item_id } = await stocked('Hand lamp', 6);
  await refused('keep', 'issue.send', { location_id: store, batch_id, quantity: 1, purpose: 'loan', holder_id: P.keep, due_on: day(1) }, 'forbidden');
  await refused('keep', 'issue.send', { location_id: store, batch_id, quantity: 1, purpose: 'loan', holder_id: P.eng }, 'missing_fields');
  await refused('emp', 'issue.send', { location_id: store, batch_id, quantity: 1, purpose: 'loan', holder_id: P.eng, due_on: day(1) }, 'forbidden');
  const k = await issue(batch_id, 4, {}, false);
  await refused('keep', 'issue.receive', { issue_id: k, quantity: 4 }, 'forbidden');
  await refused('eng', 'issue.receive', { issue_id: k, quantity: 3 }, 'missing_fields');
  const r = await db.as('eng').ok('issue.receive', { issue_id: k, quantity: 3, note: 'One was not in the box' });
  assert.equal(Number(r.not_received), 1);
  assert.deepEqual([await bal(batch_id, 'issued'), await bal(batch_id, 'transit')], [3, 1]);
  await db.as('keep').ok('issue.recover', { issue_id: k, quantity: 1, note: 'Found on the shelf' });
  assert.equal(await bal(batch_id, 'quarantine'), 1);
  assert.equal(await free(item_id), 2);
  await db.as('keep').ok('issue.extend', { issue_id: k, extended_to: day(9), reason: 'Works extended' });
  const row = await db.one('select due_on::text, extended_to::text from public.stock_issues where id = $1', [k]);
  assert.notEqual(row.due_on, row.extended_to);
  const mine = await db.as('eng').rpc('stock_overview', ['mine']);
  assert.ok(mine.held.some((x) => x.id === k));
  assert.equal((await giveBack(k, 3)).ok, true);
});

test('I15: a kit that comes back without a part is not cleared silently', async () => {
  const { batch_id, item_id } = await stocked('Crimping kit', 1, { itemOpts: { tracking: 'serial', category: 'tool', parts: ['Case', 'Die set', 'Charger'] }, serials: ['CK-1'] });
  const k = await issue(batch_id, 1);
  const c = await db.as('eng').ok('issue.return', { issue_id: k, quantity: 1 });
  await refused('eng', 'issue.accept', { closing_id: c.closing_id, good: 1 }, 'forbidden');
  await refused('keep', 'issue.accept', { closing_id: c.closing_id, good: 1, poor: 0, missing_parts: ['Die set'] }, 'missing_fields');
  await db.as('keep').ok('issue.accept', { closing_id: c.closing_id, good: 1, poor: 0, missing_parts: ['Die set'], note: 'Die set not in the case' });
  assert.equal(await free(item_id), 0);
  assert.equal(await bal(batch_id, 'quarantine'), 1);
  const q = await db.one(`select * from public.stock_cases where batch_id = $1 and kind = 'missing_part'`, [batch_id]);
  assert.equal(q.owner_id, P.eng); assert.equal(q.state, 'open');
});

test('I16: a replaced label opens nothing, and a scan in another place never moves the unit', async () => {
  const { batch_id } = await stocked('Flow meter', 1, { itemOpts: { tracking: 'serial', category: 'tool' }, serials: ['FM-3'] });
  const one = await db.as('keep').ok('stock.label', { batch_id });
  assert.equal((await db.as('emp').rpc('scan_stock', [one.token])).id, batch_id);
  await refused('keep', 'stock.label', { batch_id }, 'missing_fields');
  const two = await db.as('keep').ok('stock.label', { batch_id, reason: 'Scratched' });
  const old = await db.as('emp').rpc('scan_stock', [one.token]);
  assert.equal(old.state, 'replaced'); assert.equal(old.id, undefined);
  assert.equal((await db.as('emp').rpc('scan_stock', [two.token])).state, 'current');
  assert.equal((await db.as('emp').rpc('scan_stock', ['nonsense'])).state, 'unknown');
  await assert.rejects(db.as('emp').q('select token from public.stock_labels'), /permission denied/);
  const r = await db.as('emp').ok('case.open', { batch_id, kind: 'wrong_place', seen_at_id: siteA, note: 'On the pallet' });
  assert.ok(r.case_id); assert.equal(await bal(batch_id, 'accepted', store), 1);
});

test('I17 and I18: an uncalibrated meter is held for accurate work, and a falling reading needs a reason', async () => {
  const { batch_id } = await stocked('Insulation tester', 1, { itemOpts: { tracking: 'serial', category: 'tool', needs_calibration: true }, serials: ['IT-2'] });
  const send = (o) => ({ location_id: store, batch_id, quantity: 1, purpose: 'loan', holder_id: P.eng, due_on: day(2), ...o });
  await refused('keep', 'issue.send', send({ accurate_work: true }), 'policy_hold', /calibration/);
  const sc = await db.as('eng').ok('schedule.save', { batch_id, kind: 'calibration', title: 'Yearly calibration', every_days: 365, next_on: day(1), document_id: await paper('eng', 'Old certificate'), owner_id: P.keep });
  await db.q(`select app.fire_timer(x) from public.timers x where x.subject_type = 'stock_schedule' and x.subject_id = $1 and x.state = 'pending'`, [sc.schedule_id]);
  await db.q('select app.schedule_due($1)', [sc.schedule_id]);
  const cases = await db.q('select * from public.stock_services where schedule_id = $1', [sc.schedule_id]);
  assert.equal(cases.length, 1, 'one case for one due date');
  await db.as('keep').ok('service.send', { service_id: cases[0].id, vendor: 'Metrology lab', expected_on: day(3) });
  await db.as('keep').ok('service.back', { service_id: cases[0].id, work_done: 'Calibrated' });
  await refused('eng', 'service.verify', { service_id: cases[0].id, outcome: 'pass', test_result: 'In tolerance', document_id: await paper('eng', 'Certificate') }, 'missing_fields');
  await db.as('eng').ok('service.verify', { service_id: cases[0].id, outcome: 'pass', test_result: 'In tolerance', calibrated_until: day(365), document_id: await paper('eng', 'Certificate') });
  const k = await db.as('keep').ok('issue.send', send({ accurate_work: true }));
  await db.as('eng').ok('issue.receive', { issue_id: k.issue_id, quantity: 1 });
  await db.as('eng').ok('reading.record', { batch_id, reading: 100, unit: 'h' });
  await refused('eng', 'reading.record', { batch_id, reading: 90, unit: 'h' }, 'policy_hold', /100/);
  await refused('eng', 'reading.record', { batch_id, reading: 5, unit: 'h', is_reset: true }, 'missing_fields');
  const r = await db.as('eng').ok('reading.record', { batch_id, reading: 5, unit: 'h', is_reset: true, reason: 'Meter replaced' });
  assert.equal(Number(r.total), 105);
});

test('I19 and S11: a missed transfer of two is recorded first, and only one light is adjusted', async () => {
  const { batch_id } = await stocked('Pool light', 42);
  const c = await count('cycle', { cutoff_at: hoursAgo(0.01) });
  const z = await c.zone(store, 'keep2', 'Lights');
  const l = await db.as('keep2').ok('count.line', { zone_id: z, batch_id, quantity: 39, condition: 'serviceable' });
  // blind: the counter sees no expected figure while counting
  const seen = await db.as('keep2').rpc('get_stock_count', [c.id]);
  assert.equal(seen.blind, true); assert.equal(seen.lines[0].expected, null); assert.equal(seen.lines[0].difference, null);
  await assert.rejects(db.as('keep2').q('select * from public.stock_count_lines'), /permission denied/);
  await db.as('keep2').ok('count.declare', { zone_id: z, state: 'counted' });
  const doc = await paper('keep', 'Count sheet');
  await refused('keep', 'adjust.submit', { line_id: l.line_id, bucket: 'accepted', cause: 'Unknown', corrective: 'Look again', document_id: doc }, 'policy_hold', /second/);
  await refused('keep2', 'count.recount', { line_id: l.line_id, quantity: 39, note: 'Same' }, 'authority_conflict');
  await db.as('rev').ok('count.recount', { line_id: l.line_id, quantity: 39, note: 'Neighbouring bins checked' });
  assert.equal(Number(await db.val('select app.line_variance($1)', [l.line_id])), -3);
  await refused('keep', 'count.close', { count_id: c.id }, 'policy_hold');
  // the signed transfer of two happened before the count
  const t = await db.as('keep').ok('transfer.request', { from_location_id: store, to_location_id: siteA, reason: 'Never posted', expected_on: day(0), lines: [{ batch_id, quantity: '2' }] });
  await db.decideAll(t.request_id, 'pm');
  await refused('keep', 'transfer.send', { transfer_id: t.transfer_id, contact: 'Driver', condition: 'Good', occurred_at: hoursAgo(30) }, 'missing_evidence');
  const when = await db.val(`select (observed_at - interval '1 millisecond')::text from public.stock_count_lines where id = $1`, [l.line_id]);
  await db.as('keep').ok('transfer.send', { transfer_id: t.transfer_id, contact: 'Driver', condition: 'Good', occurred_at: when, document_id: await paper('keep', 'Signed slip') });
  assert.equal(Number(await db.val('select app.line_variance($1)', [l.line_id])), -1);
  const a = await db.as('keep').ok('adjust.submit', { line_id: l.line_id, bucket: 'accepted', cause: 'One light not found', corrective: 'Lock the cage', document_id: doc });
  assert.equal(Number(a.difference), -1);
  assert.deepEqual((await db.gates(a.request_id)).map((g) => g.requirement).sort(), ['FIN', 'REV']);
  assert.equal(await db.val('select app.person_can_read_document($1, $2)', [P.rev, doc]), true, 'the reviewer can open the evidence');
  assert.equal(await db.val('select app.person_can_read_document($1, $2)', [P.emp, doc]), false);
  await db.decideAll(a.request_id, 'rev', 'samuel');
  assert.equal(await bal(batch_id, 'accepted', store), 39);
  assert.equal(await db.val('select quantity::int from public.stock_count_lines where id = $1', [l.line_id]), 39, 'the first count is kept');
  await db.as('keep').ok('count.close', { count_id: c.id });
});

test('I20 and S12: a disposal needs two different people, proof, and separate stock for recovered parts', async () => {
  const { batch_id, item_id } = await stocked('Old pump', 1, { itemOpts: { tracking: 'serial', category: 'equipment' }, serials: ['OP-1'] });
  const motor = await item('Recovered motor', { tracking: 'serial', category: 'component' });
  const doc = await paper('keep', 'Condition report');
  const ask = { batch_id, location_id: store, quantity: 1, method: 'scrap', reason: 'Casing cracked', condition: 'Not repairable', document_id: doc };
  await refused('keep', 'disposal.submit', ask, 'invalid_input');
  await db.as('keep').ok('stock.hold', { batch_id, location_id: store, quantity: 1, reason: 'Casing cracked' });
  const d = await db.as('keep').ok('disposal.submit', ask);
  await refused('keep', 'disposal.release', { disposal_id: d.disposal_id, recipient: 'Scrap yard', document_id: doc }, 'policy_hold');
  const gates = await db.gates(d.request_id);
  assert.deepEqual(gates.map((g) => g.requirement).sort(), ['FIN', 'MGT']);
  const fin = gates.find((g) => g.requirement === 'FIN'), mgt = gates.find((g) => g.requirement === 'MGT');
  assert.equal((await db.decide(fin.id, 'samuel')).ok, true);
  assert.equal((await db.decide(mgt.id, 'samuel')).ok, false, 'one manager cannot take both decisions');
  assert.equal(await bal(batch_id, 'quarantine'), 1);
  assert.equal((await db.decide(mgt.id, 'burook')).ok, true);
  await refused('keep', 'disposal.release', { disposal_id: d.disposal_id, recipient: 'Scrap yard' }, 'missing_evidence');
  await db.as('keep').ok('disposal.release', { disposal_id: d.disposal_id, recipient: 'Scrap yard', document_id: await paper('keep', 'Weighbridge ticket'), recovered: [{ item_id: motor, quantity: '1', serial: 'MT-9' }] });
  assert.equal(await db.val('select coalesce(sum(quantity), 0)::int from public.stock_balances where batch_id = $1', [batch_id]), 0);
  const part = await db.one('select * from public.stock_batches where item_id = $1', [motor]);
  assert.equal(part.parent_id, batch_id); assert.equal(await bal(part.id, 'quarantine'), 1);
  assert.equal((await db.as('keep').rpc('get_stock_unit', [batch_id])).gone, true, 'the retired unit keeps its record');
  assert.equal(await free(item_id), 0);
});

test('I21: a hired tool blocks the closure of its project until it is back with its owner', async () => {
  const lift = await item('Scissor lift', { category: 'equipment', tracking: 'serial' });
  const s = await supply(lift, 1, { project_id: A.id, location_id: siteA });
  const r = await receive(s, 1, { serials: ['SL-1'], owner_kind: 'lessor', owner_name: 'Lift Hire', owner_due_on: day(5) });
  const b = r.batch_ids[0];
  await db.as('eng').ok('stock.assess', { batch_id: b, location_id: siteA, accepted: 1, document_id: await paper('eng', 'Lift check') });
  assert.equal(await free(lift, siteA), 0, 'goods of others are never free company stock');
  const text = async () => (await db.as('pm').rpc('get_project_stock', [A.id])).blockers.map((x) => x.text).join(' | ');
  assert.match(await text(), /Scissor lift.*Lift Hire/);
  await refused('pm', 'project.request_close', { project_id: A.id, handover_ref: 'H1', finance_reconciliation: 'R1', unresolved_obligations: 'none' }, 'policy_hold', /Stock of this project/);
  await refused('keep', 'stock.handback', { batch_id: b, location_id: siteA, quantity: 1, recipient: 'Lift Hire driver' }, 'missing_evidence');
  await db.as('keep').ok('stock.handback', { batch_id: b, location_id: siteA, quantity: 1, recipient: 'Lift Hire driver', document_id: await paper('keep', 'Signed return') });
  assert.doesNotMatch(await text(), /Scissor lift \(LC-AST/);
});

test('Goods of a client can be used only on the authorised project', async () => {
  const panel = await item('Client panel', { category: 'equipment', tracking: 'serial' });
  const s = await supply(panel, 1, { project_id: B.id });
  const r = await receive(s, 1, { serials: ['CP-1'], owner_kind: 'client', owner_name: 'Airport Group' });
  await assess(r.batch_ids[0], 1);
  await refused('keep', 'issue.send', { location_id: store, batch_id: r.batch_ids[0], quantity: 1, purpose: 'installation', project_id: A.id, holder_id: P.eng }, 'policy_hold', /belongs to Airport Group/);
  // someone outside the project learns that it exists, not whose it is
  const seen = await db.as('emp').rpc('get_stock_unit', [r.batch_ids[0]]);
  assert.equal(seen.full, false); assert.equal(seen.unit.owner_name, null); assert.equal(seen.moves.length, 0);
});

test('A reservation is used up by its issue, once, and moves with a transfer', async () => {
  const { batch_id, item_id } = await stocked('Junction box', 20);
  const d = await demand(A.id, item_id, 12);
  const r = await db.as('keep').ok('demand.reserve', { demand_id: d, location_id: store, quantity: 12 });
  const k = await issue(batch_id, 5, { purpose: 'installation', project_id: A.id, reservation_id: r.reservation_id, due_on: null });
  assert.ok(k);
  assert.equal(await free(item_id), 8);
  await refused('keep', 'issue.send', { location_id: store, batch_id, quantity: 9, purpose: 'loan', holder_id: P.eng, due_on: day(1) }, 'policy_hold', /Only 8/);
  const t = await db.as('keep').ok('transfer.request', { from_location_id: store, to_location_id: siteA, reservation_id: r.reservation_id, reason: 'To site', expected_on: day(1), lines: [{ batch_id, quantity: '7' }] });
  await db.decideAll(t.request_id, 'pm');
  await db.as('keep').ok('transfer.send', { transfer_id: t.transfer_id, contact: 'Driver', condition: 'Good' });
  assert.equal(await free(item_id), 8, 'the free balance is unchanged');
  assert.equal(Number(await db.val('select app.demand_covered($1)', [d])), 12);
  const line = await db.val('select id from public.stock_transfer_lines where transfer_id = $1', [t.transfer_id]);
  await db.as('keep2').ok('transfer.receive', { transfer_id: t.transfer_id, lines: [{ line_id: line, good: '7', damaged: '' }] });
  assert.equal(Number(await db.val('select app.demand_covered($1)', [d])), 12);
  assert.equal(await free(item_id, siteA), 0, 'it arrives already claimed');
});

test('Reorder levels suggest a quantity from free and incoming stock, adjusted to the pack', async () => {
  const { item_id } = await stocked('Cable tie', 10, { itemOpts: { category: 'consumable', technical: true } });
  assert.equal(await db.val('select app.reorder_brief(i) from public.stock_items i where id = $1', [item_id]), null);
  await refused('keep', 'item.levels', { item_id, reorder_at: 20, target: 100, pack_size: 25 }, 'forbidden');
  await db.as('burook').ok('item.levels', { item_id, reorder_at: 20, target: 100, pack_size: 25 });
  const r = await db.val('select app.reorder_brief(i) from public.stock_items i where id = $1', [item_id]);
  assert.equal(r.low, true); assert.equal(Number(r.suggest), 100);
  await supply(item_id, 40);
  assert.equal((await db.val('select app.reorder_brief(i) from public.stock_items i where id = $1', [item_id])).low, false);
});

test('The ledger cannot be edited, and nobody writes stock tables directly', async () => {
  await assert.rejects(db.q('update public.stock_moves set quantity = 1 where id = (select min(id) from public.stock_moves)'));
  await assert.rejects(db.q('delete from public.stock_receipts'));
  for (const who of ['burook', 'keep']) await assert.rejects(db.as(who).q(`update public.stock_balances set quantity = 99`), /permission denied/);
  await assert.rejects(db.anon().q('select * from public.stock_items'), /permission denied/);
  await assert.rejects(db.as('keep').q('select app.stock_free(null, null)'), /permission denied/);
  for (const v of ['now', 'items', 'places', 'mine', 'deliveries', 'requests', 'moves', 'counts', 'services', 'value']) for (const who of ['keep', 'emp', 'acc', 'burook', 'eng']) await db.as(who).rpc('stock_overview', [v]);
  assert.equal(await db.as('emp').rpc('stock_overview', ['value']), null);
  for (const [fn, table] of Object.entries({ get_stock_item: 'stock_items', get_stock_unit: 'stock_batches', get_stock_place: 'stock_locations', get_stock_supply: 'stock_supplies', get_stock_demand: 'stock_demands', get_stock_issue: 'stock_issues', get_stock_transfer: 'stock_transfers', get_stock_service: 'stock_services', get_stock_case: 'stock_cases', get_stock_count: 'stock_counts', get_stock_change: 'stock_adjustments' })) {
    for (const r of await db.q(`select id from public.${table}`)) for (const who of ['burook', 'keep', 'emp']) { const v = await db.as(who).rpc(fn, [r.id]); if (who === 'burook') assert.ok(v, `${fn} is empty for management`); }
  }
  assert.ok((await db.as('keep').rpc('search', ['nozzle'])).stock.length > 0);
  const id = await db.val(`select id from public.processes where code = 'SUPPLIES'`);
  assert.ok((await db.val('select app.build_process_report($1, current_date, now())', [id])).stock.counts);
  // a report produced late never shows what was recorded after its cutoff
  const old = (await db.val("select app.build_process_report($1, current_date - 30, now() - interval '30 days')", [id])).stock;
  for (const k of ['moves', 'waiting', 'owed', 'cases', 'needs', 'overdue', 'counts', 'services']) assert.deepEqual(old[k], [], k);
});
