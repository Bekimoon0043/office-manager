// Volume 06: procurement and logistics. The T numbers are the acceptance tests of page 18; the two
// worked examples of pages 15 and 16 are checked with their expected quantities and amounts.
import { test, before, after, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { createDb } from './helpers/db.mjs';
import * as f from './helpers/flows.mjs';

let db, A, B, P, store, siteA, SA, SB, SC, BUD;
const day = f.dayIn;

before(async () => {
  db = await createDb();
  await f.cast(db);
  await db.addPerson('pm2', 'Abel Worku', { division: 'EMH' });
  await db.addPerson('eng2', 'Ruth Haile', { division: 'EMH', roles: [{ role: 'ENG' }, { role: 'BUY' }] });
  await db.addPerson('keep', 'Yonas Desta', { division: 'EMH', roles: [{ role: 'STORE' }] });
  await db.addPerson('keep2', 'Sara Mulu', { division: 'EMH', roles: [{ role: 'STORE' }] });
  await db.addPerson('acc', 'Bethel Assefa', { division: 'AIT', roles: [{ role: 'ACC' }] });
  await db.addPerson('buy', 'Biruk Lemma', { division: 'EMH', roles: [{ role: 'BUY' }] });
  await db.addPerson('buy2', 'Liya Tadesse', { division: 'EMH', roles: [{ role: 'BUY' }] });
  P = Object.fromEntries(Object.entries(db.people).map(([k, v]) => [k, v.id]));
  A = await f.executingProject(db, { name: 'Lakeside fountain', client: 'Lakeside Hotels', packages: [{ code: 'WP1', name: 'Nozzles', weight: 100, measurement: 'quantity', unit: 'nozzle', baseline_quantity: 60 }] });
  B = await f.executingProject(db, { name: 'Airport screen', client: 'Airport Group', by: 'pm2', pm: 'pm2', packages: [{ code: 'WP1', name: 'Screens', weight: 100, measurement: 'milestone' }] });
  const place = async (name, kind, project_id) => (await db.as('burook').ok('stock.place', { name, kind, project_id, custodian_id: P.keep, backup_id: P.keep2 })).location_id;
  store = await place('Main store', 'store', null);
  siteA = await place('Lakeside site store', 'site', A.id);
  [SA, SB, SC] = [await supplier('Aqua Trade'), await supplier('Blue Pipes'), await supplier('Cascade Import')];
  BUD = await budget(A.id, 5000000);
});
// the budget postings and the stock ledger agree after every single test
afterEach(async () => {
  assert.deepEqual(await db.q('select * from app.stock_integrity()'), []);
  assert.deepEqual(await db.q('select * from app.buying_integrity()'), []);
});
after(async () => { await db?.close(); });

async function refused(who, op, payload, code, re) {
  const r = await db.as(who).cmd(op, payload);
  assert.equal(r.ok, false, `${op} should be refused for ${who}`);
  if (code) assert.equal(r.code, code, `${op}: ${r.code} ${r.message}`);
  if (re) assert.match(r.message, re);
  return r;
}
const paper = async (who, title = 'Record', project = null, cls = project ? 'FILE.A36' : 'FILE.C06') => (await db.addDocument(who, { title, class_code: cls, project_id: project })).document_id;
const val = (sql, ...a) => db.val(sql, a);
async function supplier(name, { bank = true, ...o } = {}) {
  const s = await db.as('acc').ok('supplier.save', { legal_name: name, kind: 'trader', country: 'Ethiopia', contact: 'Known sales desk', ...o });
  if (bank) await payee(s.supplier_id, `100-${name.length}`);
  return s.supplier_id;
}
async function payee(supplier_id, account, currency = 'ETB') {
  const r = await db.as('acc').ok('payee.submit', { supplier_id, beneficiary: 'The supplier', bank: 'Awash Bank', account, currency, confirmed_with: 'Sales desk, on the number in the file', document_id: await paper('acc', 'Bank confirmation') });
  await db.decideAll(r.request_id, 'samuel', 'rev');
  return r.payee_id;
}
const budget = async (project_id, amount, o = {}) => (await db.as('samuel').ok('budget.save', { project_id, name: 'Equipment', currency: 'ETB', tax_basis: 'included', amount, reason: 'Approved cost plan', ...o })).budget_id;
const money = async (id) => { const b = await val('select app.budget_figures($1)', id); return [b.amount, b.exposure, b.recognised, b.open, b.available].map(Number); };
async function item(name, o = {}) {
  const r = await db.as('keep').ok('item.save', { name, category: 'component', tracking: 'quantity', unit: 'piece', model: `${name} M1`, specification: `${name} to the data sheet`, technical: true, aliases: [], parts: [], ...o });
  const s = await db.as('keep').ok('item.submit', { item_id: r.item_id });
  await db.decideAll(s.request_id, 'rev');
  return r.item_id;
}
/** F01 and F02: one cleared line. */
async function need(item_id, quantity, { who = 'eng', project = A.id, bud = BUD, clear = true, ...o } = {}) {
  const r = await db.as(who).ok('request.save', { title: 'Basin materials', purpose: 'Basin works', project_id: project, location_id: project === A.id ? siteA : store, item_id, quantity: String(quantity), needed_on: day(20), budget_id: bud, ...o });
  if (!clear) return r;
  await db.as(who).ok('request.submit', { request_id: r.request_id });
  const req = await val(`select id from public.approval_requests where subject_type = 'buy_need' and subject_id = $1 and state = 'open'`, r.need_id);
  if (req) await db.decideAll(req, 'burook');
  assert.equal(await val('select state from public.buy_needs where id = $1', r.need_id), 'cleared');
  return r.need_id;
}
const figures = async (id) => { const n = await val('select app.need_figures($1)', id); return Object.fromEntries(Object.entries(n).filter(([k]) => k !== 'as_of').map(([k, v]) => [k, Number(v)])); };
const roundData = (o = {}) => ({ title: 'Basin materials', min_offers: '1', exception_kind: 'single_source', exception_reason: 'One qualified supplier for this test', currency: 'ETB', tax_basis: 'included', delivery_point: 'Site store', budget_basis: 'Cost plan', respond_by: day(3), accountant_id: P.acc, suppliers: [], ...o });
async function round(need_ids, o = {}) {
  const r = await db.as('acc').ok('round.save', roundData({ need_ids: [need_ids].flat(), ...o }));
  await db.decideAll(r.request_id, 'samuel');
  assert.equal(await val('select state from public.buy_rounds where id = $1', r.round_id), 'open');
  return r.round_id;
}
const lineOf = (round_id, need_id) => val('select id from public.buy_round_lines where round_id = $1 and need_id = $2', round_id, need_id);
/** rows: [need, units, price, extra]. */
async function offer(round_id, supplier_id, rows, { verdict = 'compliant', ...o } = {}) {
  const lines = [];
  for (const [n, units, unit_price, x] of rows) lines.push({ line: await lineOf(round_id, n), model: 'Model as asked', units: String(units), unit_price: String(unit_price), ...x });
  const r = await db.as('acc').ok('offer.save', { round_id, supplier_id, quote_no: `Q-${randomUUID().slice(0, 6)}`, issued_on: day(0), expires_on: day(15), currency: 'ETB', tax_basis: 'included', lines, costs: [], document_id: await paper('acc', 'Proforma', A.id, 'FILE.A30'), extract_id: await paper('acc', 'Technical pages', A.id, 'FILE.A28'), ...o });
  if (verdict) await assess(r.offer_id, verdict);
  return r.offer_id;
}
async function assess(offer_id, verdict, who = 'eng', approver = 'burook') {
  const rows = await db.q(`select id from public.buy_offer_lines where offer_id = $1 and tech_state <> 'not_needed'`, [offer_id]);
  if (!rows.length) return null;
  const r = await db.as(who).ok('offer.assess', { offer_id, lines: rows.map((l) => ({ line: l.id, result: verdict, note: 'Compared with the data sheet' })) });
  await db.decideAll(r.request_id, approver);
  return r.request_id;
}
const award = async (offer_id, rows, o = {}) => ({ offer_id, rationale: 'Lowest eligible offer', buyer_id: P.buy, promised_on: day(10), location_id: siteA, lines: await Promise.all(rows.map(async ([n, q]) => ({ line: await val('select y.id from public.buy_offer_lines y join public.buy_round_lines r on r.id = y.round_line_id where y.offer_id = $1 and r.need_id = $2', offer_id, n), quantity: String(q) }))), terms: [], ...o });
async function order(offer_id, rows, { until = 'confirmed', ...o } = {}) {
  const r = await db.as('acc').ok('order.propose', await award(offer_id, rows, o));
  await db.decideAll(r.request_id, 'samuel');
  if (until !== 'approved') await send(r.order_id, o.buyer_id ? Object.keys(P).find((k) => P[k] === o.buyer_id) : 'buy', until);
  return r.order_id;
}
async function send(order_id, who = 'buy', until = 'confirmed') {
  const total = await val('select total from public.buy_orders where id = $1', order_id);
  await db.as(who).ok('order.place', { order_id, channel: 'Email', recipient: 'Sales desk', total });
  if (until === 'confirmed') await db.as(who).ok('order.confirm', { order_id, reference: 'OC-1', differences: [], document_id: await paper(who, 'Confirmation', A.id, 'FILE.A32') });
}
/** One need, one round, one offer, one order. */
async function bought(name, quantity, price, { needs = {}, itemOpts = {}, offerOpts = {}, sup = SA, ...o } = {}) {
  const item_id = await item(name, itemOpts);
  const n = await need(item_id, quantity, needs);
  const z = await round(n, o.round);
  const off = await offer(z, sup, [[n, quantity, price]], offerOpts);
  const id = await order(off, [[n, quantity]], o);
  const l = await db.one(`select id, supply_id from public.buy_order_lines where order_id = $1 and kind <> 'charge'`, [id]);
  return { id, need: n, round: z, offer: off, line: l.id, supply: l.supply_id, item: item_id };
}
const receive = async (supply_id, quantity, o = {}, who = 'keep') => (await db.as(who).ok('supply.receive', { supply_id, quantity, serials: [], ...o })).batch_ids[0];
const inspect = async (batch_id, accepted, held = 0, rejected = 0, o = {}, who = 'eng') => db.as(who).cmd('stock.assess', { batch_id, location_id: siteA, accepted, held, rejected, note: held + rejected ? 'Seal damaged' : null, document_id: await paper(who, 'Inspection record', A.id), ...o });
async function arrive(supply_id, quantity) { const b = await receive(supply_id, quantity); const r = await inspect(b, quantity); assert.equal(r.ok, true, r.message); return b; }
const totals = async (id) => { const t = await val('select app.supply_totals(s) from public.stock_supplies s where s.id = $1', id); return Object.fromEntries(Object.entries(t).map(([k, v]) => [k, Number(v)])); };
const state = (id) => val('select state from public.buy_orders where id = $1', id);
const cash = async (id) => { const m = await val('select app.order_money($1)', id); return Object.fromEntries(Object.entries(m).map(([k, v]) => [k, k === 'currency' ? v : Number(v)])); };
const term = (order_id, no) => val('select id from public.buy_terms where order_id = $1 and no = $2', order_id, no);
/** F08 and F09: a payment that reached the bank and was checked. */
async function pay(payload, upto = 'paid') {
  const r = await db.as('acc').ok('payment.submit', { reason: 'Agreed payment step', ...payload });
  await db.decideAll(r.request_id, 'samuel');
  if (upto === 'paid') await settle(r.payment_id);
  return r.payment_id;
}
async function settle(payment_id) {
  const amount = await val('select amount from public.buy_payments where id = $1', payment_id);
  const r = await db.as('acc').ok('payment.record', { payment_id, amount, paid_on: day(0), bank_ref: `FT-${randomUUID().slice(0, 8)}`, document_id: await paper('acc', 'Bank advice') });
  await db.decideAll(r.request_id, 'rev');
  assert.equal(await val('select state from public.buy_payments where id = $1', payment_id), 'paid');
}
async function invoice(order_id, line, quantity, amount, o = {}) {
  return db.as('acc').ok('invoice.save', { order_id, number: `INV-${randomUUID().slice(0, 6)}`, issued_on: day(0), amount, lines: [{ line, quantity: String(quantity), amount: String(amount) }], document_id: await paper('acc', 'Invoice'), ...o });
}

test('T01: a technical item needs the technical approval whoever asks for it', async () => {
  const pump = await item('Circulation pump');
  const r = await db.as('acc').ok('request.save', { title: 'Office pump', purpose: 'Replacement', project_id: A.id, item_id: pump, quantity: '1', needed_on: day(20), technical: false, routine_reason: 'Finance knows this pump', budget_id: BUD });
  await db.as('acc').ok('request.submit', { request_id: r.request_id });
  assert.equal(await val('select state from public.buy_needs where id = $1', r.need_id), 'review');
  const req = await val(`select id from public.approval_requests where subject_type = 'buy_need' and subject_id = $1`, r.need_id);
  assert.deepEqual((await db.gates(req)).map((g) => g.requirement), ['TEC']);
  assert.equal((await db.decide((await db.gates(req))[0].id, 'acc')).ok, false);
  await refused('acc', 'round.save', roundData({ need_ids: [r.need_id] }), 'policy_hold', /not cleared/);
  // returned, corrected, approved
  assert.equal((await db.decide((await db.gates(req))[0].id, 'burook', 'return', { reason: 'State the head' })).ok, true);
  const work = await db.as('acc').rpc('my_work');
  assert.ok(work.next.some((x) => x.type === 'buy_request' && x.action === 'Correct your request'));
  await refused('eng', 'request.line', { request_id: r.request_id, need_id: r.need_id, item_id: pump, quantity: '1', needed_on: day(20) }, 'forbidden');
  await db.as('acc').ok('request.line', { request_id: r.request_id, need_id: r.need_id, item_id: pump, quantity: '1', needed_on: day(20), specification: '12 m head', budget_id: BUD });
  await db.as('acc').ok('request.submit', { request_id: r.request_id });
  const again = await val(`select id from public.approval_requests where subject_type = 'buy_need' and subject_id = $1 and state = 'open'`, r.need_id);
  await db.decideAll(again, 'burook');
  assert.equal(await val('select state from public.buy_needs where id = $1', r.need_id), 'cleared');
  // a plain item on the approved list goes on without a technical decision
  const tape = await item('Marking tape', { technical: false, category: 'consumable' });
  await need(tape, 3);
});

test('F01: a new technical line needs its specification, a second request for the same need a reason, and the bill of quantities is a limit', async () => {
  const r = await db.as('eng').ok('request.save', { title: 'Special valve', purpose: 'Basin works', project_id: A.id, description: 'Special valve', specification: 'DN50', unit: 'piece', quantity: '2', needed_on: day(20) });
  await refused('eng', 'request.submit', { request_id: r.request_id }, 'missing_evidence', /Special valve/);
  const it = await item('Basin valve');
  await need(it, 5);
  const two = await need(it, 5, { clear: false });
  await refused('eng', 'request.submit', { request_id: two.request_id }, 'duplicate', /already asked/);
  const boq = await item('Drain grate');
  await need(boq, 8, { boq_ref: 'B.12', boq_quantity: '10' });
  const over = await need(boq, 4, { boq_ref: 'b.12', boq_quantity: '10', overlap_reason: 'Second basin', clear: false });
  await refused('eng', 'request.submit', { request_id: over.request_id }, 'policy_hold', /allows 10/);
  await refused('buy', 'request.save', { title: 'x', purpose: 'y', project_id: A.id }, 'forbidden');
});

test('T02: 60 needed, 12 reserved and 8 on the way leave 40 to buy, and reserved units are not used twice', async () => {
  const it = await item('Fan nozzle');
  const on = async (q, project_id, on = day(5)) => (await db.as('keep').ok('supply.save', { item_id: it, quantity: q, supplier: 'Aqua Trade', order_reference: 'PO-1', buyer_id: P.eng2, location_id: store, expected_on: on, project_id })).supply_id;
  const b = await receive(await on(12, null), 12);
  await db.as('eng').ok('stock.assess', { batch_id: b, location_id: store, accepted: 12, held: 0, rejected: 0, document_id: await paper('eng', 'Inspection') });
  const eight = await on(8, null);
  const n = await need(it, 60);
  const d = await val('select demand_id from public.buy_needs where id = $1', n);
  await db.as('keep').ok('demand.reserve', { demand_id: d, location_id: store, quantity: 12 });
  await db.as('keep').ok('need.inbound', { need_id: n, supply_id: eight, quantity: 8 });
  assert.deepEqual(await figures(n), { needed: 60, from_stock: 12, inbound: 8, ordered: 0, late: 0, late_undecided: 0, gap: 40, gap_in_time: 40 });
  // neither the reserved nor the assigned units can serve another need
  const other = await need(it, 12, { overlap_reason: 'Second basin' });
  await refused('keep', 'demand.reserve', { demand_id: await val('select demand_id from public.buy_needs where id = $1', other), location_id: store, quantity: 1 }, 'policy_hold');
  await refused('keep', 'need.inbound', { need_id: other, supply_id: eight, quantity: 1 }, 'policy_hold');
  // the delivery slips: nothing is bought twice until the project owner decides
  await db.as('keep').ok('supply.save', { supply_id: eight, item_id: it, quantity: 8, supplier: 'Aqua Trade', order_reference: 'PO-1', buyer_id: P.eng2, location_id: store, expected_on: day(40) });
  assert.equal((await figures(n)).late_undecided, 8);
  await refused('acc', 'round.save', roundData({ need_ids: [n] }), 'policy_hold', /late/);
  await refused('eng', 'need.plan', { need_id: n, supply_id: eight, plan: 'replace', note: 'x' }, 'forbidden');
  await db.as('pm').ok('need.plan', { need_id: n, supply_id: eight, plan: 'replace', note: 'The basin opens before that' });
  assert.equal((await figures(n)).gap, 48);
  await refused('pm', 'demand.cancel', { demand_id: d, reason: 'x' }, 'policy_hold', /purchase request/);
});

test('T03: two orders for the same remaining demand, only the needed quantity is committed', async () => {
  const it = await item('Ring light');
  const n = await need(it, 10);
  const z = await round(n);
  const [o1, o2] = [await offer(z, SA, [[n, 10, 100]]), await offer(z, SB, [[n, 10, 110]])];
  const before = await money(BUD);
  const r1 = await db.as('acc').ok('order.propose', await award(o1, [[n, 10]]));
  const r2 = await db.as('acc').ok('order.propose', await award(o2, [[n, 10]]));
  const g1 = (await db.gates(r1.request_id))[0].id, g2 = (await db.gates(r2.request_id))[0].id;
  const both = await Promise.all([db.decide(g1, 'samuel'), db.decide(g2, 'samuel')]);
  assert.deepEqual(both.map((x) => x.ok).sort(), [false, true]);
  assert.match(both.find((x) => !x.ok).message, /still needed|finished|sourcing/);
  assert.equal(Number(await val(`select sum(a.quantity) from public.buy_allocations a join public.buy_order_lines l on l.id = a.line_id join public.buy_orders o on o.id = l.order_id where a.need_id = $1 and app.order_live(o.state)`, n)), 10);
  assert.equal((await money(BUD))[1] - before[1], both[0].ok ? 1000 : 1100);
});

test('T04 and T05: two revisions count as one supplier, and a required factory must answer', async () => {
  const it = await item('Jet nozzle');
  const n = await need(it, 10);
  const z = await round(n, { min_offers: '2', exception_kind: null, exception_reason: null, suppliers: [{ supplier_id: SC, rule: 'offer' }, { supplier_id: SA, rule: 'may' }, { supplier_id: SB, rule: 'may' }] });
  const first = await offer(z, SA, [[n, 10, 120]]);
  const second = await offer(z, SA, [[n, 10, 100]]);
  const counts = async () => val('select app.round_line_counts($1)', await lineOf(z, n));
  assert.equal(Number((await counts()).eligible), 1);
  assert.deepEqual((await db.q('select revision_no, is_current from public.buy_offers where round_id = $1 order by 1', [z])).map((x) => [x.revision_no, x.is_current]), [[1, false], [2, true]]);
  await refused('acc', 'order.propose', await award(first, [[n, 10]]), 'stale_version');
  await refused('acc', 'order.propose', await award(second, [[n, 10]]), 'policy_hold', /1 of 2 valid offers/);
  await offer(z, SB, [[n, 10, 130]]);
  assert.equal(Number((await counts()).eligible), 2);
  await refused('acc', 'order.propose', await award(second, [[n, 10]]), 'policy_hold', /Cascade Import is required/);
  // the factory declines: only a changed instruction by Finance lets the award go on
  await db.as('acc').ok('round.invite', { round_id: z, supplier_id: SC, declined: true, note: 'No capacity' });
  await refused('acc', 'order.propose', await award(second, [[n, 10]]), 'policy_hold', /declined/);
  const c = await db.as('acc').ok('round.save', roundData({ round_id: z, min_offers: '2', exception_kind: 'excused', exception_reason: 'The factory has no capacity', suppliers: [{ supplier_id: SA, rule: 'may' }] }));
  assert.equal((await db.decide((await db.gates(c.request_id))[0].id, 'acc')).ok, false);
  await db.decideAll(c.request_id, 'samuel');
  await order(second, [[n, 10]]);
});

test('two companies of one group count as one offer', async () => {
  const twin = await supplier('Aqua Trade Export', { related_to: SA });
  const it = await item('Foam nozzle');
  const n = await need(it, 4);
  const z = await round(n, { min_offers: '2', exception_kind: null });
  const o = await offer(z, SA, [[n, 4, 100]]);
  await offer(z, twin, [[n, 4, 101]]);
  await refused('acc', 'order.propose', await award(o, [[n, 4]]), 'policy_hold', /1 of 2 valid offers/);
});

test('T06: the lowest price that fails the specification is not eligible, and a substitute needs its own technical decision', async () => {
  const it = await item('Valve actuator');
  const n = await need(it, 4);
  const z = await round(n, { alternatives_ok: true });
  const bad = await offer(z, SC, [[n, 4, 50]], { verdict: 'failed' });
  await refused('acc', 'order.propose', await award(bad, [[n, 4]]), 'policy_hold', /no technical approval/);
  const sub = await offer(z, SB, [[n, 4, 60, { model: 'Other brand X', substitute: 'true' }]], { verdict: null });
  await refused('acc', 'order.propose', await award(sub, [[n, 4]]), 'policy_hold', /no technical approval/);
  const row = await val('select id from public.buy_offer_lines where offer_id = $1', sub);
  await refused('eng', 'offer.assess', { offer_id: sub, lines: [{ line: row, result: 'compliant' }] }, 'invalid_input', /different model/);
  await refused('acc', 'offer.assess', { offer_id: sub, lines: [{ line: row, result: 'accepted', note: 'x' }] }, 'forbidden');
  await assess(sub, 'accepted');
  await order(sub, [[n, 4]]);
});

test('T07: an expired proforma stops the award until the supplier extends it in writing', async () => {
  const it = await item('Dosing pump');
  const n = await need(it, 1);
  const z = await round(n);
  const o = await offer(z, SA, [[n, 1, 5000]], { issued_on: day(-20), expires_on: day(0) });
  const proposal = await db.as('acc').ok('order.propose', await award(o, [[n, 1]]));
  await db.q(`update public.buy_offers set expires_on = $2 where id = $1`, [o, day(-2)]);
  const g = (await db.gates(proposal.request_id))[0].id;
  assert.match((await db.decide(g, 'samuel')).message, /ended on/);
  await refused('acc', 'offer.extend', { offer_id: o, expires_on: day(9) }, 'missing_evidence');
  await db.as('acc').ok('offer.extend', { offer_id: o, expires_on: day(9), document_id: await paper('acc', 'Extension', A.id, 'FILE.A30') });
  assert.equal((await db.decide(g, 'samuel')).ok, true);
  assert.equal(await state(proposal.order_id), 'approved');
});

test('T08: after an authority swap nobody decides both sides of one purchase; the case is held for an alternate', async () => {
  const X = await f.executingProject(db, { name: 'Swap case', client: 'Swap client' });
  const bud = await budget(X.id, 10000);
  const n = await need(await item('Level probe'), 2, { who: 'pm', project: X.id, bud });      // burook gave the technical decision
  const sw = await db.as('samuel').ok('routing.propose', { mode: 'project_pair', project_id: X.id, tec_holder_id: P.samuel, fin_holder_id: P.burook, reason: 'Workload' });
  await db.decideAll(sw.request_id, 'burook');
  const r = await db.as('acc').ok('round.save', roundData({ need_ids: [n] }));
  const g = (await db.gates(r.request_id))[0];
  assert.equal(g.state, 'held');
  assert.equal((await db.decide(g.id, 'burook')).ok, false, 'the holder decided the technical side');
  assert.equal((await db.decide(g.id, 'samuel')).ok, false, 'no longer the financial authority here');
  assert.ok(await val(`select count(*)::int from public.exceptions where state = 'open' and subject_id = $1`, r.request_id) > 0, 'management sees it');
  assert.equal((await db.as('burook').cmd('round.adjust', roundData({ round_id: r.round_id, min_offers: '1' }))).ok, false, 'no way round it through a correction');
  const alt = await db.as('burook').ok('routing.propose', { mode: 'transaction', gate_id: g.id, holder_id: P.samuel, reason: 'Independent financial decision' });
  await db.decideAll(alt.request_id, 'samuel');
  assert.equal((await db.decide(g.id, 'samuel')).ok, true);
  assert.equal(await val('select state from public.buy_rounds where id = $1', r.round_id), 'open');
});

test('T09: a repeated award makes one order and one commitment; other content under the same key is refused', async () => {
  const it = await item('Control cable', { unit: 'metre' });
  const n = await need(it, 100);
  const z = await round(n);
  const o = await offer(z, SA, [[n, 100, 12.5]]);
  const before = await money(BUD);
  const key = randomUUID();
  const body = await award(o, [[n, 100]]);
  const r = await db.as('acc').ok('order.propose', body, key);
  assert.equal((await db.as('acc').ok('order.propose', body, key)).order_id, r.order_id);
  const changed = await db.as('acc').cmd('order.propose', { ...body, rationale: 'Another reason' }, key);
  assert.equal(changed.code, 'idempotency_conflict');
  assert.equal(Number(await val('select count(*) from public.buy_orders where round_id = $1', z)), 1);
  const g = (await db.gates(r.request_id))[0];
  const k2 = randomUUID();
  const yes = { gate_id: g.id, expected_revision: 1, outcome: 'approve', reason: null, extra: {} };
  await db.as('samuel').ok('approval.decide', yes, k2);
  await db.as('samuel').ok('approval.decide', yes, k2);
  assert.equal((await money(BUD))[1] - before[1], 1250);
  assert.equal(Number(await val(`select count(*) from public.stock_supplies where order_reference = (select po_no from public.buy_orders where id = $1)`, r.order_id)), 1);
});

test('T10: the buyer cannot order more than approved; a change is approved first and may not exceed need or budget', async () => {
  const x = await bought('Spare lamp', 10, 100, { until: 'approved' });
  await refused('buy2', 'order.place', { order_id: x.id, channel: 'Email', recipient: 'Desk', total: 1000 }, 'not_found');
  await refused('eng', 'order.place', { order_id: x.id, channel: 'Email', recipient: 'Desk', total: 1000 }, 'forbidden');
  await refused('buy', 'order.place', { order_id: x.id, channel: 'Email', recipient: 'Desk', total: 1200 }, 'policy_hold', /approved change/);
  await refused('acc', 'order.amend', { order_id: x.id, reason: 'Two more', lines: [{ line: x.line, quantity: '12' }] }, 'policy_hold', /more of/);
  await refused('buy', 'order.amend', { order_id: x.id, reason: 'x', lines: [{ line: x.line, price: '90' }] }, 'forbidden');
  await send(x.id);
  const before = await money(BUD);
  const c = await db.as('acc').ok('order.amend', { order_id: x.id, reason: 'Better price', lines: [{ line: x.line, price: '90' }] });
  assert.equal((await money(BUD))[1], before[1], 'nothing moves before the decision');
  await db.decideAll(c.request_id, 'samuel');
  assert.equal((await money(BUD))[1] - before[1], -100);
  assert.deepEqual(await db.one('select state, version, total::float from public.buy_orders where id = $1', [x.id]), { state: 'approved', version: 2, total: 900 });
  await send(x.id);
  // the supplier answers with something else
  const y = await bought('Spare ballast', 2, 100, { until: 'placed' });
  const r = await db.as('buy').ok('order.confirm', { order_id: y.id, reference: 'OC-9', differences: ['price', 'delivery date'], note: 'Price is 120', document_id: await paper('buy', 'Confirmation', A.id, 'FILE.A32') });
  assert.equal(r.state, 'held');
  await refused('acc', 'payment.submit', { order_id: y.id, term_id: await term(y.id, 1), amount: 200, reason: 'x' }, 'policy_hold');
});

test('T11: a buyer neither receives, inspects nor checks their own purchase', async () => {
  const x = await bought('Junction box', 4, 50, { buyer_id: P.eng2, needs: { receiver_id: undefined } });   // eng2 is an engineer and the buyer
  await refused('eng2', 'factory.submit', { line_id: x.line, lot: 'L1', passed: 4, test_note: 'ok', document_id: await paper('eng2', 'Test', A.id, 'FILE.A33') }, 'forbidden', /bought/);
  const b = await receive(x.supply, 4);
  assert.match((await inspect(b, 4, 0, 0, {}, 'eng2')).message, /bought these goods/);
  assert.equal((await inspect(b, 4)).ok, true);
  const s = await db.as('eng2').ok('advance.claim', { order_id: x.id, amount: 200, spent_on: day(0), supplier: 'Aqua Trade', receipt_no: 'R-11', method: 'cash', line_id: x.line, quantity: '4', prior_note: 'Finance agreed by phone', document_id: await paper('eng2', 'Receipt') });
  await refused('eng2', 'advance.check', { settlement_id: s.settlement_id, outcome: 'verified' }, 'forbidden', /your own/);
  await refused('buy', 'advance.check', { settlement_id: s.settlement_id, outcome: 'verified' });
  await db.as('acc').ok('advance.check', { settlement_id: s.settlement_id, outcome: 'verified' });
  await refused('eng2', 'advance.claim', { order_id: x.id, amount: 200, spent_on: day(0), supplier: 'aqua  trade', receipt_no: 'r-11', method: 'cash', line_id: x.line, quantity: '4', prior_note: 'x', document_id: await paper('eng2', 'Receipt copy') }, 'duplicate');
  const y = await db.as('acc').ok('payment.submit', { settlement_id: s.settlement_id });
  await db.decideAll(y.request_id, 'samuel'); await settle(y.payment_id);
  await refused('acc', 'payment.submit', { settlement_id: s.settlement_id }, 'policy_hold', /already being repaid/);
});

test('Worked example, Addis Ababa, and T12: 4 from stock, 16 bought, ETB 80 returned', async () => {
  const it = await item('Cable gland');
  const own = await val(`select id from public.buy_budgets where id = $1`, await budget(A.id, 20000, { name: 'Glands' }));
  const s0 = (await db.as('keep').ok('supply.save', { item_id: it, quantity: 4, supplier: 'Aqua Trade', order_reference: 'PO-0', buyer_id: P.eng2, location_id: store, expected_on: day(1) })).supply_id;
  const b0 = await receive(s0, 4);
  await db.as('eng').ok('stock.assess', { batch_id: b0, location_id: store, accepted: 4, held: 0, rejected: 0, document_id: await paper('eng', 'Inspection') });
  const n = await need(it, 20, { bud: own });
  const d = await val('select demand_id from public.buy_needs where id = $1', n);
  await db.as('keep').ok('demand.reserve', { demand_id: d, location_id: store, quantity: 4 });
  assert.equal((await figures(n)).gap, 16);
  const z = await round(n, { min_offers: '2', exception_kind: null });
  await offer(z, SA, [[n, 16, 720]], { costs: [{ kind: 'delivery', status: 'known', amount: '480', payee: 'supplier' }] });
  const b = await offer(z, SB, [[n, 16, 745]]);
  await offer(z, SC, [[n, 16, 690]], { costs: [{ kind: 'delivery', status: 'known', amount: '300', payee: 'supplier' }], verdict: 'failed' });
  const page = await db.as('acc').rpc('get_buy_round', { p_id: z });
  assert.deepEqual(page.offers.map((o) => [o.supplier, Number(o.comparison.compare_total)]).sort(), [['Aqua Trade', 12000], ['Blue Pipes', 11920], ['Cascade Import', 11340]]);
  assert.equal(Number(page.lines[0].counts.eligible), 2);
  const id = await order(b, [[n, 16]]);
  const l = await db.one('select id, supply_id from public.buy_order_lines where order_id = $1', [id]);
  assert.deepEqual(await money(own), [20000, 11920, 0, 11920, 8080]);
  // the advance
  await refused('acc', 'advance.request', { order_id: id, amount: 12000, purpose: 'Local purchase', settle_by: day(5) }, 'missing_fields');
  const a = await db.as('acc').ok('advance.request', { order_id: id, amount: 12000, purpose: 'Local purchase', settle_by: day(5), over_reason: 'Rounded to whole notes' });
  await db.decideAll(a.request_id, 'samuel');
  await refused('buy', 'advance.return', { advance_id: a.advance_id, amount: 1, receipt_no: 'x', spent_on: day(0) }, 'invalid_transition', /not confirmed/);
  await settle(a.payment_id);
  const bal = async () => Number(await val('select app.advance_balance($1)', a.advance_id));
  const spend = async (quantity, amount, receipt_no) => (await db.as('buy').ok('advance.spend', { advance_id: a.advance_id, amount, spent_on: day(0), supplier: 'Blue Pipes', receipt_no, method: 'cash', line_id: l.id, quantity: String(quantity), document_id: await paper('buy', 'Receipt') })).settlement_id;
  const first = await spend(12, 8940, 'BP-1');
  await refused('acc', 'advance.check', { settlement_id: first, outcome: 'verified' }, 'policy_hold', /accepted first/);
  await arrive(l.supply_id, 12);
  await db.as('acc').ok('advance.check', { settlement_id: first, outcome: 'verified' });
  assert.equal(await bal(), 3060);
  assert.deepEqual(await money(own), [20000, 11920, 8940, 2980, 8080]);
  await arrive(l.supply_id, 4);
  await db.as('acc').ok('advance.check', { settlement_id: await spend(4, 2980, 'BP-2'), outcome: 'verified' });
  assert.equal(await bal(), 80);
  await refused('buy', 'advance.spend', { advance_id: a.advance_id, amount: 100, spent_on: day(0), supplier: 'Blue Pipes', receipt_no: 'BP-3', method: 'cash', document_id: await paper('buy', 'Receipt') }, 'policy_hold', /80.00 left/);
  await refused('acc', 'order.close', { order_id: id, note: 'Done' }, 'policy_hold', /advance is not settled/);
  const back = await db.as('buy').ok('advance.return', { advance_id: a.advance_id, amount: 80, receipt_no: 'CR-1', spent_on: day(0), document_id: await paper('buy', 'Cash receipt') });
  assert.equal(await bal(), 80, 'returned cash counts after the check');
  await db.as('acc').ok('advance.check', { settlement_id: back.settlement_id, outcome: 'verified' });
  assert.equal(await bal(), 0);
  assert.equal(await val('select state from public.buy_advances where id = $1', a.advance_id), 'settled');
  // all 20 stand ready for the same requirement
  assert.equal(Number(await val('select app.demand_covered($1)', d)), 20);
  assert.deepEqual([(await figures(n)).gap, (await figures(n)).from_stock, (await figures(n)).ordered], [0, 4, 16]);
  const c = await db.as('acc').ok('order.close', { order_id: id, note: 'Two receipts matched' });
  assert.equal((await db.decide((await db.gates(c.request_id))[0].id, 'acc')).ok, false);
  await db.decideAll(c.request_id, 'rev');
  assert.equal(await state(id), 'closed');
  assert.deepEqual(await money(own), [20000, 11920, 11920, 0, 8080]);
});

test('T13: changed bank details on an invoice stop every waiting payment until both checks are done again', async () => {
  const s = await supplier('Delta Pumps');
  const x = await bought('Booster pump', 2, 1000, { sup: s, terms: [{ name: 'Deposit', kind: 'deposit', percent: '50' }, { name: 'After acceptance', kind: 'receipt', percent: '50' }] });
  const y = await pay({ order_id: x.id, term_id: await term(x.id, 1), amount: 1000 }, 'approved');
  await invoice(x.id, x.line, 2, 2000, { bank_changed: true });
  assert.equal(await val('select state from public.buy_payments where id = $1', y), 'held');
  await refused('acc', 'payment.record', { payment_id: y, amount: 1000, paid_on: day(0), bank_ref: 'FT-13', document_id: await paper('acc', 'Advice') }, 'invalid_transition', /stopped/);
  await refused('acc', 'payment.submit', { payment_id: y }, 'policy_hold', /stopped/);
  const p = await db.as('acc').ok('payee.submit', { supplier_id: s, beneficiary: 'Delta Pumps', bank: 'Dashen', account: '777', currency: 'ETB', confirmed_with: 'Known sales desk', document_id: await paper('acc', 'Confirmation') });
  assert.deepEqual((await db.gates(p.request_id)).map((g) => g.requirement).sort(), ['FIN', 'REV']);
  await db.decideAll(p.request_id, 'samuel', 'rev');
  // verified details still need a fresh payment approval
  assert.equal(await val('select state from public.buy_payments where id = $1', y), 'held');
  const again = await db.as('acc').ok('payment.submit', { payment_id: y });
  await db.decideAll(again.request_id, 'samuel'); await settle(y);
  assert.deepEqual((await db.q('select state from public.buy_payees where supplier_id = $1 order by version', [s])).map((r) => r.state), ['replaced', 'verified']);
});

test('T14 and T19: a deposit makes no stock, and stopping the order keeps the money visible until it is back', async () => {
  const x = await bought('Submersible pump', 10, 1000, { terms: [{ name: 'Deposit', kind: 'deposit', percent: '30' }, { name: 'After acceptance', kind: 'receipt', percent: '70' }] });
  await refused('acc', 'payment.submit', { order_id: x.id, term_id: await term(x.id, 1), amount: 3500, reason: 'x' }, 'policy_hold', /Only ETB 3,000.00/);
  await refused('acc', 'payment.submit', { order_id: x.id, term_id: await term(x.id, 2), amount: 7000, reason: 'x' }, 'policy_hold', /Match the invoice/);
  await pay({ order_id: x.id, term_id: await term(x.id, 1), amount: 3000 });
  assert.deepEqual(await totals(x.supply).then((t) => [t.arrived, t.accepted, t.undelivered]), [0, 0, 10]);
  assert.equal(Number(await val('select count(*) from public.stock_batches where supply_id = $1', x.supply)), 0);
  assert.deepEqual(await cash(x.id).then((m) => [m.paid, m.deposits, m.accepted_value, m.paid_not_accepted, m.left_to_pay]), [3000, 3000, 0, 3000, 7000]);
  const before = await money(BUD);
  const stop = await db.as('acc').ok('order.cancel', { order_id: x.id, reason: 'The basin was redesigned', retained: 500, document_id: await paper('acc', 'Supplier letter', A.id) });
  assert.deepEqual((await db.gates(stop.request_id)).map((g) => g.requirement).sort(), ['FIN', 'PM']);
  await db.decideAll(stop.request_id, 'samuel', 'pm');
  assert.equal((await money(BUD))[1] - before[1], -9500);
  const c = { order_id: x.id };
  assert.equal(await state(c.order_id), 'cancelled');
  const m = await cash(c.order_id);
  assert.deepEqual([m.total, m.supplier_owes], [500, 2500]);
  const k = await db.one(`select * from public.buy_cases where order_id = $1 and kind = 'recovery'`, [c.order_id]);
  assert.equal(Number(k.amount), 2500);
  assert.equal(k.owner_id, P.acc);
  await refused('acc', 'claim.close', { case_id: k.id, note: 'x' }, 'policy_hold', /still owes ETB 2,500.00/);
  await refused('acc', 'credit.save', { order_id: c.order_id, kind: 'refund', amount: 2600, reference: 'RF-1', dated_on: day(0), document_id: await paper('acc', 'Bank advice') }, 'policy_hold');
  const r = await db.as('acc').ok('credit.save', { order_id: c.order_id, case_id: k.id, kind: 'refund', amount: 2500, reference: 'RF-1', dated_on: day(0), document_id: await paper('acc', 'Bank advice') });
  await db.decideAll(r.request_id, 'rev');
  assert.equal((await cash(c.order_id)).supplier_owes, 0);
  await db.as('acc').ok('claim.close', { case_id: k.id, note: 'Money received' });
});

test('Worked example, China, with T15, T16 and T17: one shipment, exact shares, 42 then 60 accepted', async () => {
  const own = await budget(A.id, 500000, { name: 'Imported equipment' });
  const [nozzle, light] = [await item('Nozzle assembly'), await item('Underwater light')];
  const n1 = await need(nozzle, 60, { bud: own }), n2 = await need(light, 20, { bud: own });
  const z = await round([n1, n2], { rates: [{ currency: 'CNY', rate: '20', on: day(0), source: 'Bank selling rate' }] });
  const cn = await supplier('Guangzhou Fountain Factory', { bank: false, kind: 'manufacturer', country: 'China' });
  await payee(cn, 'CN-1', 'CNY');
  const o = await offer(z, cn, [[n1, 60, 200], [n2, 20, 300]], { currency: 'CNY' });
  const id = await order(o, [[n1, 60], [n2, 20]], { international: true, coordinator_id: P.buy, backup_id: P.buy2, delivery_term: 'FOB Guangzhou', factory_check: true, terms: [{ name: 'Deposit', kind: 'deposit', percent: '30' }, { name: 'Before dispatch', kind: 'dispatch', percent: '70' }] });
  assert.deepEqual(await db.one('select total::float, currency, rate::float from public.buy_orders where id = $1', [id]), { total: 18000, currency: 'CNY', rate: 20 });
  assert.deepEqual((await db.q('select amount::float from public.buy_terms where order_id = $1 order by no', [id])).map((t) => t.amount), [5400, 12600]);
  assert.deepEqual(await money(own), [500000, 360000, 0, 360000, 140000]);
  const L = Object.fromEntries((await db.q('select * from public.buy_order_lines where order_id = $1', [id])).map((l) => [l.item_id === nozzle ? 'n' : 'l', l]));
  await pay({ order_id: id, term_id: await term(id, 1), amount: 5400 });
  // the balance waits for the independent factory inspection of the current order
  await refused('acc', 'payment.submit', { order_id: id, term_id: await term(id, 2), amount: 12600, reason: 'x' }, 'policy_hold', /factory inspection/);
  const lots = [{ line: L.n.id, quantity: '60', marks: 'LX-1', gross_kg: '120', packages: '6' }, { line: L.l.id, quantity: '20', marks: 'LX-2', gross_kg: '30', packages: '2' }];
  const h = (await db.as('buy').ok('shipment.save', { title: 'Guangzhou to Addis Ababa', mode: 'sea', origin: 'Guangzhou', destination: 'Addis Ababa', coordinator_id: P.buy, backup_id: P.buy2, planned_on: day(2), lots })).shipment_id;
  await refused('buy', 'shipment.release', { shipment_id: h, note: 'Go' }, 'policy_hold', /passed the factory inspection/);
  for (const [line, q] of [[L.n.id, 60], [L.l.id, 20]]) {
    const r = await db.as('eng').ok('factory.submit', { line_id: line, lot: 'Lot 1', passed: q, failed: 0, test_note: 'Pressure and light test', document_id: await paper('eng', 'Factory test', A.id, 'FILE.A33') });
    await db.decideAll(r.request_id, 'burook');
  }
  await pay({ order_id: id, term_id: await term(id, 2), amount: 12600 });
  assert.deepEqual(await cash(id).then((m) => [m.paid, m.left_to_pay]), [18000, 0]);
  await refused('buy2', 'shipment.dispatch', { shipment_id: h, dispatched_on: day(0), forecast_on: day(8), carrier_ref: 'BL-1' }, 'invalid_transition');
  await db.as('buy').ok('shipment.release', { shipment_id: h, note: 'Packing checked' });
  // charges: divided once, to the cent
  const carrier = await supplier('Red Sea Forwarding', { kind: 'service' });
  const charge = async (kind, amount, basis, x = {}) => {
    const r = await db.as('acc').ok('charge.submit', { shipment_id: h, kind, description: `${kind} ${x.line_id ? x.line_id.slice(0, 4) : ''}`, stage: 'actual', amount, currency: 'ETB', basis, supplier_id: carrier, document_id: await paper('acc', 'Charge invoice'), ...x });
    await db.decideAll(r.request_id, 'samuel');
    return r.charge_id;
  };
  await charge('freight', 45000, 'weight'); await charge('insurance', 3600, 'value');
  await charge('assessment', 24000, 'direct', { line_id: L.n.id }); await charge('assessment', 18000, 'direct', { line_id: L.l.id });
  await refused('acc', 'charge.submit', { shipment_id: h, kind: 'freight', description: 'Freight', stage: 'actual', amount: 45000, currency: 'ETB', basis: 'weight', supplier_id: carrier, document_id: await paper('acc', 'Charge invoice') }, 'duplicate');
  await charge('inland', 9000, 'weight');
  const landed = await val('select app.landed($1)', id);
  assert.deepEqual(landed.lines.map((l) => [Number(l.goods), Number(l.total), Number(l.per_unit)]), [[240000, 309600, 5160], [120000, 150000, 7500]]);
  assert.equal(Number(landed.total), 459600);
  assert.equal((await money(own))[1], 459600);
  assert.equal((await cash(id)).total, 18000, 'charges do not change what the factory is owed');
  // arrival: 20 lights pass, 48 nozzles come, six are held
  await db.as('buy').ok('shipment.dispatch', { shipment_id: h, dispatched_on: day(0), forecast_on: day(8), carrier_ref: 'BL-1', document_id: await paper('buy', 'Bill of lading', A.id, 'FILE.A34') });
  await db.as('buy').ok('shipment.arrive', { shipment_id: h, arrived_on: day(0) });
  assert.equal((await totals(L.n.supply_id)).arrived, 0, 'reaching the gate is not a receipt');
  await arrive(L.l.supply_id, 20);
  const b = await receive(L.n.supply_id, 48);
  assert.equal((await inspect(b, 42, 6)).ok, true);
  let t = await totals(L.n.supply_id);
  assert.deepEqual([t.accepted, t.undelivered, t.still_needed], [42, 12, 18]);
  const k = await db.one(`select * from public.buy_cases where order_id = $1 and kind = 'rejected'`, [id]);
  assert.equal(Number(k.quantity), 6);
  await refused('acc', 'order.close', { order_id: id, note: 'x' }, 'policy_hold', /18 pieces .*not accepted/);
  // six fail and go back; six replacements and the twelve missing arrive
  await db.as('eng').ok('stock.assess', { batch_id: b, location_id: siteA, bucket: 'quarantine', accepted: 0, held: 0, rejected: 6, note: 'Cracked', document_id: await paper('eng', 'Second test', A.id) });
  await db.as('keep').ok('supply.return', { batch_id: b, location_id: siteA, quantity: 6, note: 'Returned to the factory', document_id: await paper('keep', 'Return note', A.id) });
  await db.as('buy').ok('claim.propose', { case_id: k.id, remedy: 'replacement', note: 'Six free pieces with the missing twelve', document_id: await paper('buy', 'Factory letter', A.id) });
  await refused('buy', 'claim.close', { case_id: k.id, note: 'x' }, 'policy_hold', /still to be accepted/);
  const [r1, r2] = [await receive(L.n.supply_id, 6, { replacement: true }), await receive(L.n.supply_id, 12)];
  assert.equal((await inspect(r1, 6)).ok, true); assert.equal((await inspect(r2, 12)).ok, true);
  t = await totals(L.n.supply_id);
  assert.deepEqual([t.arrived, t.returned, t.accepted, t.still_needed], [66, 6, 60, 0]);
  await db.as('buy').ok('claim.close', { case_id: k.id, note: 'All good' });
  assert.equal((await cash(id)).paid, 18000);
  assert.equal(Number(await val('select count(*) from public.buy_orders where round_id = $1', z)), 1);
  assert.equal(Number(await val('select app.demand_covered(demand_id) from public.buy_needs where id = $1', n1)), 60);
  // the invoice is settled by the money already paid, then the order closes
  const v = await db.as('acc').ok('invoice.save', { order_id: id, number: 'GZ-88', issued_on: day(0), amount: 18000, lines: [{ line: L.n.id, quantity: '60', amount: '12000' }, { line: L.l.id, quantity: '20', amount: '6000' }], document_id: await paper('acc', 'Invoice') });
  const mm = await db.as('acc').ok('invoice.match', { invoice_id: v.invoice_id }); await db.decideAll(mm.request_id, 'rev');
  for (const y of await db.q(`select id, amount from public.buy_payments where order_id = $1`, [id])) await db.as('acc').ok('invoice.apply', { invoice_id: v.invoice_id, source: y.id, amount: y.amount });
  const c = await db.as('acc').ok('order.close', { order_id: id, note: 'Reconciled', warranty_owner: P.eng, service_on: day(90) });
  await db.decideAll(c.request_id, 'rev');
  assert.deepEqual(await money(own), [500000, 459600, 459600, 0, 40400]);
  // the shipment closes only with every document checked
  await refused('buy', 'shipment.end', { shipment_id: h, note: 'x' }, 'policy_hold', /Commercial invoice/);
  for (const y of await db.q('select id from public.buy_papers where shipment_id = $1', [h])) await db.as('buy').ok('shipment.paper', { paper_id: y.id, state: 'verified', source: 'Customs agent', document_id: await paper('buy', 'Shipping paper', A.id, 'FILE.A34') });
  await db.as('buy').ok('shipment.end', { shipment_id: h, note: 'Complete' });
});

test('T18: the same invoice under another name is held, and only the accepted part is paid', async () => {
  const twin = await supplier('Hydra Service', { related_to: SB });
  const x = await bought('Filter housing', 10, 100, { sup: SB });
  await arrive(x.supply, 6);
  const v = await invoice(x.id, x.line, 10, 1000, { number: 'BP/2026/77' });
  assert.equal(v.state, 'registered');
  const y = await bought('Filter lid', 10, 100, { sup: twin });
  const dup = await invoice(y.id, y.line, 10, 1000, { number: 'BP 2026 77' });
  assert.deepEqual([dup.state, dup.duplicate_of], ['held', v.ref]);
  await refused('acc', 'invoice.match', { invoice_id: dup.invoice_id }, 'policy_hold', /duplicate/);
  await refused('acc', 'invoice.clear', { invoice_id: dup.invoice_id, decision: 'duplicate', note: 'x' }, 'forbidden');
  await db.as('rev').ok('invoice.clear', { invoice_id: dup.invoice_id, decision: 'duplicate', note: 'Same bill' });
  const m = await db.as('acc').ok('invoice.match', { invoice_id: v.invoice_id });
  assert.equal(Number(m.matched), 600);
  await db.decideAll(m.request_id, 'rev');
  await refused('acc', 'payment.submit', { order_id: x.id, term_id: await term(x.id, 1), amount: 1000, invoice_id: v.invoice_id, reason: 'x' }, 'policy_hold');
  await pay({ order_id: x.id, term_id: await term(x.id, 1), amount: 600, invoice_id: v.invoice_id });
  assert.equal(await val('select app.invoice_open($1)', v.invoice_id).then(Number), 0);
});

test('T20: an old approval link decides nothing', async () => {
  const x = await bought('Pressure gauge', 2, 100, { until: 'approved' });
  const c1 = await db.as('acc').ok('order.amend', { order_id: x.id, reason: 'Later', arrives_on: day(12) });
  const g = (await db.gates(c1.request_id))[0];
  assert.equal((await db.decide(g.id, 'samuel', 'return', { reason: 'Ask again' })).ok, true);
  const old = await db.decide(g.id, 'samuel');
  assert.equal(old.ok, false);
  // a need corrected after it was sent: the first link is dead
  const it = await item('Drain pump');
  const n = await need(it, 1);
  const r = await db.as('acc').ok('round.save', roundData({ need_ids: [n] }));
  const gate = (await db.gates(r.request_id))[0];
  const wrong = await db.as('samuel').cmd('approval.decide', { gate_id: gate.id, expected_revision: 7, outcome: 'approve', reason: null, extra: {} });
  assert.equal(wrong.code, 'stale_version');
  await db.as('acc').ok('round.cancel', { round_id: r.round_id, reason: 'Not now' });
  assert.equal((await db.decide(gate.id, 'samuel')).ok, false);
});

test('page 5: a 48-piece carton for 40 needs a stated reason, and the eight extra stay visible', async () => {
  const it = await item('Hose clamp');
  const n = await need(it, 40);
  const z = await round(n);
  const o = await offer(z, SA, [[n, 1, 960, { factor: '48', unit_name: 'carton' }]]);
  await refused('acc', 'order.propose', await award(o, [[n, 40]]), 'missing_fields', /48 pieces must be bought/);
  const id = await order(o, [[n, 40]], { surplus_reason: 'Project pays, eight stay in the store' });
  const rows = (await db.q(`select a.need_id is null as extra, a.quantity::float q from public.buy_allocations a join public.buy_order_lines l on l.id = a.line_id where l.order_id = $1 order by 1`, [id]));
  assert.deepEqual(rows, [{ extra: false, q: 40 }, { extra: true, q: 8 }]);
  assert.equal((await figures(n)).ordered, 40);
  const l = await db.one('select supply_id from public.buy_order_lines where order_id = $1', [id]);
  await arrive(l.supply_id, 48);
  assert.equal(Number(await val('select app.demand_covered(demand_id) from public.buy_needs where id = $1', n)), 40);
  assert.equal(Number(await val('select app.stock_free($1, $2)', it, siteA)), 8);
});

test('page 14: budget 500,000, order 300,000, 120,000 invoiced leaves 180,000 open and 200,000 available', async () => {
  const own = await budget(A.id, 500000, { name: 'Pumps' });
  const x = await bought('Main pump', 10, 30000, { needs: { bud: own } });
  await arrive(x.supply, 4);
  const v = await invoice(x.id, x.line, 4, 120000);
  const m = await db.as('acc').ok('invoice.match', { invoice_id: v.invoice_id }); await db.decideAll(m.request_id, 'rev');
  assert.deepEqual(await money(own), [500000, 300000, 120000, 180000, 200000]);
  const n = await need(await item('Second pump'), 10, { bud: own });
  const z = await round(n);
  await refused('acc', 'order.propose', await award(await offer(z, SB, [[n, 10, 25000]]), [[n, 10]]), 'policy_hold', /200,000.00 left/);
  await refused('samuel', 'budget.save', { budget_id: own, amount: 250000, reason: 'Cut' }, 'policy_hold');
  await refused('burook', 'budget.save', { budget_id: own, amount: 600000, reason: 'More' }, 'forbidden');
});

test('an unknown cost is never zero, and prices stay with the people of the money side', async () => {
  const it = await item('Mixer');
  const n = await need(it, 1);
  const z = await round(n);
  const o = await offer(z, SA, [[n, 1, 900]], { costs: [{ kind: 'customs', status: 'unknown' }] });
  await refused('acc', 'order.propose', await award(o, [[n, 1]]), 'policy_hold', /customs is unknown/);
  const eng = await db.as('eng').rpc('get_buy_round', { p_id: z });
  assert.equal(eng.offers[0].lines[0].unit_price, null);
  assert.equal(eng.offers[0].document, null);
  assert.equal(eng.offers[0].comparison, null);
  assert.ok(eng.offers[0].extract, 'the engineer sees the technical pages');
  const id = await order(o, [[n, 1]], { estimate_note: 'Customs at most 200', estimate_limit: 200, estimate_owner: P.acc });
  assert.equal((await db.as('buy').rpc('get_buy_order', { p_id: id })).order.total, 900);
  const seen = await db.as('eng').rpc('get_buy_order', { p_id: id });
  assert.equal(seen.order.total, null);
  assert.equal(seen.money, null);
  assert.equal(/[ :"]900(\.0+)?[,"} ]/.test(JSON.stringify(seen)), false, 'no price leaks through another field');
  assert.equal(await db.as('pm2').rpc('get_buy_order', { p_id: id }), null);
  assert.equal(await db.as('buy2').rpc('get_buy_order', { p_id: id }).then((x) => x?.order.total ?? null), null);
  const req = await val(`select id from public.approval_requests where subject_type = 'buy_order' and subject_id = $1`, id);
  assert.equal(await db.as('eng').rpc('get_approval', { p_id: req }), null);
  for (const t of ['buy_orders', 'buy_offers', 'buy_payees', 'buy_payments', 'buy_budgets']) await assert.rejects(db.as('burook').q(`select * from public.${t}`), /permission denied/);
});

test('the financial approver may correct the instruction while deciding it; a paused project buys nothing', async () => {
  const n = await need(await item('Strainer'), 3);
  const r = await db.as('pm').ok('round.save', roundData({ need_ids: [n] }));
  await refused('acc', 'round.adjust', roundData({ round_id: r.round_id, min_offers: '3', exception_kind: null }));
  await db.as('samuel').ok('round.adjust', roundData({ round_id: r.round_id, min_offers: '3', exception_kind: null, exception_reason: null }));
  assert.deepEqual(await db.one(`select i.min_offers, z.state from public.buy_rounds z join public.buy_instructions i on i.id = z.instruction_id where z.id = $1`, [r.round_id]), { min_offers: 3, state: 'open' });
  await refused('acc', 'round.save', roundData({ need_ids: [n] }), 'duplicate', /already being asked/);
});

test('an office purchase: a service is accepted, not stocked, and an advance without an order returns to its budget line', async () => {
  const own = await budget(null, 10000, { name: 'Office running' });
  const r = await db.as('emp').ok('request.save', { title: 'Printer service', purpose: 'Office', kind: 'service', description: 'Printer service', specification: 'Yearly service', unit: 'visit', quantity: '2', needed_on: day(20), technical: false, routine_reason: 'Office service', budget_id: own });
  await db.as('emp').ok('request.submit', { request_id: r.request_id });
  await db.decideAll(await val(`select id from public.approval_requests where subject_id = $1 and state = 'open'`, r.need_id), 'burook');
  const z = await round(r.need_id);
  const o = await offer(z, SA, [[r.need_id, 2, 1500]], { verdict: null, document_id: await paper('acc', 'Proforma', null, 'FILE.C04'), extract_id: undefined });
  const id = await order(o, [[r.need_id, 2]], { location_id: undefined, until: 'placed' });
  await db.as('buy').ok('order.confirm', { order_id: id, reference: 'OC', differences: [], document_id: await paper('buy', 'Confirmation') });
  const line = await val('select id from public.buy_order_lines where order_id = $1', id);
  await refused('buy', 'order.accept', { line_id: line, quantity: 1, period: 'June', deliverable: 'x' }, 'forbidden');
  await db.as('emp').ok('order.accept', { line_id: line, quantity: 1, period: 'First visit', deliverable: 'Serviced', document_id: await paper('emp', 'Service sheet') });
  assert.equal((await cash(id)).accepted_value, 1500);
  const a = await db.as('acc').ok('advance.request', { budget_id: own, holder_id: P.buy, amount: 1000, purpose: 'Stationery', settle_by: day(3) });
  assert.equal((await money(own))[1], 3000);
  await db.decideAll(a.request_id, 'samuel');
  assert.equal((await money(own))[1], 4000);
  await settle(a.payment_id);
  const s = await db.as('buy').ok('advance.spend', { advance_id: a.advance_id, amount: 700, spent_on: day(0), supplier: 'Paper shop', receipt_no: 'P-1', method: 'cash', document_id: await paper('buy', 'Receipt') });
  await db.as('acc').ok('advance.check', { settlement_id: s.settlement_id, outcome: 'verified' });
  const c = await db.as('buy').ok('advance.return', { advance_id: a.advance_id, amount: 300, receipt_no: 'C-1', spent_on: day(0), document_id: await paper('buy', 'Cash receipt') });
  await db.as('rev').ok('advance.check', { settlement_id: c.settlement_id, outcome: 'verified' });
  assert.deepEqual(await money(own), [10000, 3700, 700, 3000, 6300]);
});

test('an unclear bank result blocks a second payment, and a supplier credit lowers what is owed', async () => {
  const x = await bought('Chlorinator', 2, 1000, { terms: [{ name: 'Deposit', kind: 'deposit', percent: '40' }, { name: 'Second deposit', kind: 'deposit', percent: '60' }] });
  const y = await pay({ order_id: x.id, term_id: await term(x.id, 1), amount: 800 }, 'approved');
  await db.as('acc').ok('payment.unclear', { payment_id: y, note: 'The bank site stopped' });
  await refused('acc', 'payment.submit', { order_id: x.id, term_id: await term(x.id, 2), amount: 1200, reason: 'x' }, 'policy_hold', /unclear/);
  await refused('acc', 'payment.cancel', { payment_id: y, reason: 'Not paid' }, 'missing_evidence');
  await settle(y);
  const before = await money(BUD);
  const c = await db.as('acc').ok('credit.save', { order_id: x.id, kind: 'credit', amount: 100, reference: 'CN-1', dated_on: day(0), document_id: await paper('acc', 'Credit note') });
  await db.decideAll(c.request_id, 'rev');
  assert.equal((await cash(x.id)).left_to_pay, 1100);
  assert.equal((await money(BUD))[1] - before[1], -100);
});

test('late goods, late answers and open problems reach a named person, once', async () => {
  const x = await bought('Rain sensor', 5, 100, { until: 'placed' });
  await db.q(`update public.timers set fire_at = now() - interval '1 minute' where subject_type = 'buy_order' and subject_id = $1 and clock = 'answer'`, [x.id]);
  await db.q('select public.worker_tick()'); await db.q('select public.worker_tick()');
  const late = await db.q(`select recipient_id from public.inbox_items where subject_type = 'buy_order' and subject_id = $1 and title = 'A supplier has not confirmed an order'`, [x.id]);
  assert.deepEqual(late.map((r) => r.recipient_id).sort(), [P.buy, P.acc].sort());
  assert.equal(await state(x.id), 'placed', 'silence never confirms anything');
  await db.as('buy').ok('order.confirm', { order_id: x.id, reference: 'OC', differences: [], document_id: await paper('buy', 'Confirmation', A.id, 'FILE.A32') });
  await db.as('buy').ok('step.plan', { order_id: x.id, steps: [{ name: 'Production', kind: 'production', days: '10' }, { name: 'Packing list', kind: 'packing', days: '3' }, { name: 'Certificates', kind: 'documents', days: '2', beside: 'true' }] });
  const page = await db.as('pm').rpc('get_buy_order', { p_id: x.id });
  assert.equal(page.steps.length, 3);
  await db.as('buy').ok('step.report', { step_id: page.steps[0].id, note: 'Moulds broke', arrival_on: day(35) });
  assert.equal((await figures(x.need)).late_undecided, 5);
  assert.ok((await db.as('pm').rpc('my_work')).next.some((w) => w.type === 'buy_request' && /too late/.test(w.action)));
});

test('a project with open purchases does not close, and its pages, search and report show them', async () => {
  const view = await db.as('pm').rpc('get_project_buying', { p_project: A.id });
  assert.ok(view.orders.length > 5);
  assert.ok(view.blockers.length > 0);
  assert.equal(view.orders.every((o) => o.total === null), true, 'the project owner is not on the money side here');
  await refused('pm', 'project.request_close', { project_id: A.id }, 'policy_hold', /Purchases of this project/);
  assert.equal(await db.as('emp').rpc('get_project_buying', { p_project: B.id }), null);
  for (const v of ['now', 'requests', 'sourcing', 'orders', 'shipments', 'money', 'suppliers']) for (const who of ['acc', 'samuel', 'burook', 'eng', 'buy', 'emp', 'keep', 'rev', 'pm']) assert.ok(await db.as(who).rpc('buying_overview', { p_view: v }), `${v} for ${who}`);
  assert.deepEqual((await db.as('eng').rpc('buying_overview', { p_view: 'money' })).budgets, []);
  assert.deepEqual((await db.as('eng').rpc('buying_overview', { p_view: 'suppliers' })).suppliers, []);
  assert.ok((await db.as('acc').rpc('search', { p_q: 'Aqua' })).buying.length > 0);
  assert.equal((await db.as('pm2').rpc('search', { p_q: 'Chlorinator' })).buying.length, 0);
  const rep = await val(`select app.build_project_report($1, app.business_date(), now())`, A.id);
  assert.ok(rep.buying.done.length > 0 && rep.buying.orders.length > 0);
  assert.equal(JSON.stringify(rep.buying).includes('"total"'), false);
});

test('every purchasing record opens for the money side and every child leads to its page', async () => {
  const pages = { buy_request: 'get_buy_request', buy_round: 'get_buy_round', buy_order: 'get_buy_order', buy_shipment: 'get_buy_shipment', buy_supplier: 'get_buy_supplier', buy_payment: 'get_buy_payment', buy_case: 'get_buy_case', buy_budget: 'get_buy_budget' };
  const tables = { buy_request: 'buy_requests', buy_round: 'buy_rounds', buy_order: 'buy_orders', buy_shipment: 'buy_shipments', buy_supplier: 'buy_suppliers', buy_payment: 'buy_payments', buy_case: 'buy_cases', buy_budget: 'buy_budgets' };
  for (const [type, fn] of Object.entries(pages)) for (const r of await db.q(`select id from public.${tables[type]}`)) {
    assert.ok(await db.as('samuel').rpc(fn, { p_id: r.id }), `${type} ${r.id}`);
    for (const who of ['pm2', 'eng', 'buy2', 'keep']) {
      const open = await val('select app.can_read_buy($1, $2, $3)', type, r.id, P[who]);
      assert.equal((await db.as(who).rpc(fn, { p_id: r.id })) !== null, open, `${type} for ${who}`);
    }
  }
  for (const r of await db.q(`select distinct subject_type t, subject_id id from public.approval_requests where subject_type like 'buy%'`)) {
    const to = await db.as('samuel').rpc('buy_page', { p_type: r.t, p_id: r.id });
    assert.ok(to && pages[to.type], `${r.t} leads nowhere`);
  }
});

test('the project owner may stop an order with the financial approver, and an unshipped order gives its money back', async () => {
  const x = await bought('Wall bracket', 4, 250);
  const before = await money(BUD);
  const c = await db.as('pm').ok('order.cancel', { order_id: x.id, reason: 'Not needed any more', document_id: await paper('pm', 'Supplier letter', A.id) });
  assert.deepEqual((await db.gates(c.request_id)).map((g) => g.requirement), ['FIN']);
  assert.equal(await state(x.id), 'confirmed');
  await db.decideAll(c.request_id, 'samuel');
  assert.equal(await state(x.id), 'cancelled');
  assert.equal((await money(BUD))[1] - before[1], -1000);
  assert.equal(await val('select state from public.stock_supplies where id = $1', x.supply), 'closed');
  assert.equal((await figures(x.need)).gap, 4);
  assert.equal(Number(await val(`select count(*) from public.buy_cases where order_id = $1`, x.id)), 0);
});

test('no permission check answers "unknown": in SQL that would count as neither yes nor no', async () => {
  const fns = await db.q(`select p.proname n from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'app' and p.provolatile = 's' and p.prorettype = 'boolean'::regtype and oidvectortypes(p.proargtypes) = 'uuid, uuid'`);
  assert.ok(fns.length > 5);
  const ids = [A.id, B.id, ...(await db.q(`(select id from public.buy_orders limit 5) union all (select id from public.stock_supplies limit 5) union all (select id from public.documents limit 5) union all (select id from public.stock_locations limit 5)`)).map((r) => r.id)];
  const unknown = new Set();
  for (const { n } of fns) for (const id of ids) for (const who of ['pm2', 'emp', 'buy2']) if ((await val(`select app.${n}($1, $2)`, P[who], id)) === null) unknown.add(n);
  assert.deepEqual([...unknown], []);
  for (const t of ['buy_request', 'buy_round', 'buy_order', 'buy_shipment', 'buy_payment', 'buy_case', 'buy_budget', 'buy_supplier']) for (const r of await db.q(`select id from public.${{ buy_request: 'buy_requests', buy_round: 'buy_rounds', buy_order: 'buy_orders', buy_shipment: 'buy_shipments', buy_payment: 'buy_payments', buy_case: 'buy_cases', buy_budget: 'buy_budgets', buy_supplier: 'buy_suppliers' }[t]}`)) assert.notEqual(await val('select app.can_read_buy($1, $2, $3)', t, r.id, P.pm2), null, t);
});

test('the owner of the scope sees the stop they must decide, without any amount', async () => {
  const b = await bought('Stop case', 4, 1000);
  const r = await db.as('acc').ok('order.cancel', { order_id: b.id, reason: 'The design changed', lines: [], retained: 500, document_id: await paper('acc', 'Letter', A.id, 'FILE.A32') });
  const d = await db.as('pm').rpc('get_buy_order', { p_id: b.id });
  assert.equal(d.changes.length, 1);
  assert.equal(d.changes[0].review.request.id, r.request_id);
  assert.equal(d.order.sees_price, false);
  assert.ok(!('retained' in d.changes[0]) && !('proposed' in d.changes[0]) && !('before' in d.changes[0]));
  assert.doesNotMatch(JSON.stringify(d.changes), /ETB|4,000|3,500/);
  assert.ok('Total after' in (await db.as('samuel').rpc('get_approval', { p_id: r.request_id })).payload, 'finance sees the amounts');
  await db.decideAll(r.request_id, 'pm', 'samuel');
  assert.equal((await db.as('pm').rpc('get_buy_order', { p_id: b.id })).changes[0].state, 'approved');
});

test('the home list of decisions offers a project manager only the purchase decisions they may open', async () => {
  const x = await bought('Listed bracket', 4, 250);
  await db.as('acc').ok('order.cancel', { order_id: x.id, reason: 'Not needed', lines: [], document_id: await paper('acc', 'Letter', A.id, 'FILE.A32') });
  const kinds = new Map((await db.q(`select id, subject_type t from public.approval_requests`)).map((r) => [r.id, r.t]));
  for (const who of ['pm', 'samuel']) {
    const mine = ((await db.as(who).rpc('dashboard', {})).decisions).filter((d) => (kinds.get(d.request_id) ?? '').startsWith('buy_'));
    assert.ok(mine.length > 0, `${who} has a purchase decision on the list`);
    for (const d of mine) assert.ok(await db.as(who).rpc('get_approval', { p_id: d.request_id }), `${who} cannot open ${d.title}`);
  }
});

test('a processor who holds an advance on a project budget line files the receipts for it, before the money only the project may', async () => {
  P.runner = (await db.addPerson('runner', 'Abel Worku', { roles: [{ role: 'PROC' }] }))?.id ?? db.people.runner.id;
  const a = await db.as('acc').ok('advance.request', { budget_id: BUD, holder_id: P.runner, amount: 500, purpose: 'Customs stamps', settle_by: day(3) });
  const receipt = { title: 'Receipt', class_code: 'FILE.A32', project_id: A.id };
  await assert.rejects(db.addDocument('runner', receipt), 'no money received yet');
  await db.decideAll(a.request_id, 'samuel');
  await settle(a.payment_id);
  const page = await db.as('runner').rpc('get_buy_payment', { p_id: a.payment_id });
  assert.equal(page.can.settle, true);
  const doc = (await db.addDocument('runner', receipt)).document_id;
  const s = await db.as('runner').ok('advance.spend', { advance_id: a.advance_id, amount: 500, spent_on: day(0), supplier: 'Customs office', receipt_no: 'CS-1', method: 'cash', category: 'fee', original: true, document_id: doc });
  assert.equal((await db.as('acc').q('select id from public.documents where id = $1', [doc])).length, 1);
  await db.as('acc').ok('advance.check', { settlement_id: s.settlement_id, outcome: 'verified' });
});

test('Vol 14 FIN-24: three offers of 40 are compared: one matches, one has another model, one states a wrong total; nothing is waived', async () => {
  const pipe = await item('Bronze nozzle'), n = await need(pipe, 40), z = await round(n, { min_offers: '2', exception_kind: undefined, exception_reason: undefined });
  const paid = async (offer_id, total) => { // the checked reading of the paper itself
    const o = await db.one('select * from public.buy_offers where id = $1', [offer_id]); const j = (await db.as('acc').ok('assist.read', { document_id: o.document_id, kind_code: 'offer', owner_id: P.acc })).job_id;
    const all = await db.q('select * from public.ai_fields where job_id = $1', [j]); const l = await db.one('select * from public.buy_offer_lines where offer_id = $1', [offer_id]);
    const v = { supplier: 'As printed', quote_no: `R-${total}`, issued_on: day(0), currency: 'ETB', total, model: l.model, quantity: Number(l.units), unit_price: Number(l.unit_price) };
    await db.as('acc').ok('assist.field', { job_id: j, fields: all.filter((x) => v[x.key] !== undefined).map((x) => ({ id: x.id, version: x.version, value: String(v[x.key]) })) }); await db.as('acc').ok('assist.finish', { job_id: j, note: 'Checked' });
  };
  const a = await offer(z, SA, [[n, 40, 7500]], { verdict: null }), b = await offer(z, SB, [[n, 40, 7200, { substitute: 'yes', model: 'BN-2' }]], { verdict: null }), c = await offer(z, SC, [[n, 40, 7650]], { verdict: null, expires_on: null }).catch((e) => e);
  await paid(a, 300000); await paid(b, 288000); if (typeof c === 'string') await paid(c, 305000);
  const r = await db.as('acc').rpc('offer_checks', [z]), of = (name) => r.rows.filter((x) => x.offer === name).map((x) => x.text).join(' ');
  assert.match(of('Aqua Trade'), /match the total/); assert.match(of('Blue Pipes'), /Another model is offered: BN-2/); assert.equal(typeof c, 'string', String(c)); assert.match(of('Cascade Import'), /states 305,000, the lines give 306,000 ETB. Difference 1,000/);
  assert.equal(await db.as('eng').rpc('offer_checks', [z]), null, 'prices stay with the people who may see them'); assert.equal(await val('select state from public.buy_rounds where id = $1', z), 'open');
});
