// Volume 11: contracts, changes and claims. The CT numbers are its acceptance tests; the two worked
// examples and the certificate example are checked with their expected amounts and days.
import { test, before, after, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { createDb } from './helpers/db.mjs';
import * as f from './helpers/flows.mjs';

let db, A, B, P, C, L, CLIENT, MEASURER, BUD, TERM;
const S = {}; // carries the worked change from one test to the next
const day = f.dayIn;
const now = () => new Date().toISOString();

before(async () => {
  db = await createDb();
  await f.cast(db);
  await db.addPerson('pm2', 'Abel Worku', { division: 'EMH' });
  await db.addPerson('doc', 'Liya Tadesse', { division: 'AIT', roles: [{ role: 'DOC' }] });
  await db.addPerson('acc', 'Bethel Assefa', { division: 'AIT', roles: [{ role: 'ACC' }] });
  await db.addPerson('sign', 'Tsion Abebe', { division: 'AIT' });
  const g = await db.as('burook').ok('role.request_grant', { person_id: db.people.sign.id, role_code: 'SIGN', scope_type: 'company', reason: 'Board resolution', mandate_ref: 'BR-2026-04' });
  await db.decideAll(g.request_id, 'samuel');
  P = Object.fromEntries(Object.entries(db.people).map(([k, v]) => [k, v.id]));
  A = await f.executingProject(db, { name: 'Lakeside fountain', client: 'Lakeside Hotels' });
  B = await f.executingProject(db, { name: 'Airport screen', client: 'Airport Group', by: 'pm2', pm: 'pm2' });
  BUD = (await db.as('samuel').ok('budget.save', { project_id: A.id, name: 'Changed work', currency: 'ETB', tax_basis: 'included', amount: 9000000, reason: 'Approved cost plan' })).budget_id;
});
afterEach(async () => { assert.deepEqual(await db.q('select * from app.commercial_integrity()'), []); });
after(async () => { await db?.close(); });

async function refused(who, op, payload, code, re) {
  const r = await db.as(who).cmd(op, payload);
  assert.equal(r.ok, false, `${op} should be refused for ${who}`);
  if (code) assert.equal(r.code, code, `${op}: ${r.code} ${r.message}`);
  if (re) assert.match(r.message, re);
  return r;
}
const val = (sql, ...a) => db.val(sql, a);
const paper = async (who, title = 'Record', cls = 'FILE.A07', project = A.id) => (await db.addDocument(who, { title, class_code: cls, project_id: project })).document_id;
const position = async (id = C) => Object.fromEntries(Object.entries(await val('select app.com_position($1)', id)).map(([k, v]) => [k, typeof v === 'number' ? v : Number.isNaN(Number(v)) ? v : Number(v)]));
const both = (r) => db.decideAll(r.request_id, 'burook', 'samuel');

async function event(o = {}, project = A.id, contract = C) {
  const e = await db.as('eng').ok('event.log', { project_id: project, title: 'Add nozzles', request: 'Please add twelve nozzles on the north side', person: 'Client engineer', channel: 'letter', location: 'North basin', happened_at: f.inDays(-1), tags: ['change'], ...o });
  await db.as(project === A.id ? 'pm' : 'pm2').ok('event.review', { event_id: e.event_id, contract_id: contract, tags: ['change'], instruction: 'unconfirmed', owner_id: P.pm, time_effect: 'yes', cost_effect: 'yes' });
  return e.event_id;
}
const branch = async (event_id, kind, o = {}) => (await db.as('pm').ok('event.branch', { event_id, kind, owner_id: P.pm, next_step: 'Prepare it', next_check_on: day(5), ...o })).id;
async function measure(variation_id, lines, { check = true } = {}) {
  const r = await db.as('eng').ok('variation.measure', { variation_id, method: 'Joint count on site', measured_on: day(0), participants: 'Our engineer and the client engineer', document_id: await paper('eng', 'Measurement sheet', 'FILE.A36'), lines });
  if (check) await db.decideAll(r.request_id, 'rev');
  return { ...r, lines: Object.fromEntries((await db.q('select * from public.com_measure_lines where measure_id = $1', [r.measure_id])).map((l) => [l.code, l])) };
}
async function value(variation_id, lines, approve = true) {
  const r = await db.as('pm').ok('variation.value', { variation_id, effective_on: day(0), lines });
  if (approve && r.request_id) await both(r);
  return r;
}
const to = [{ name: 'Client office', address: 'Bole road', channel: 'Courier' }];
async function submit(who, o, { sign = true, send = true } = {}) {
  const r = await db.as(who).ok('submission.save', { respond_by: day(10), valid_until: day(30), owner_id: P.pm, contents: 'Letter, sheet and price', document_id: await paper(who, 'Package', 'FILE.A17'), recipients: to, ...o });
  await both(r);
  if (sign) await db.decideAll(await signature('com_offer', r.offer_id), 'sign');
  if (send) await db.as('doc').ok('proof.send', { recipient_id: await val('select id from public.com_recipients where offer_id = $1', r.offer_id), channel: 'Courier', reference: 'DHL 1', sent_at: now(), result: 'sent' });
  return { ...r, lines: Object.fromEntries((await db.q('select * from public.com_offer_lines where offer_id = $1', [r.offer_id])).map((l) => [l.key, l])) };
}
const signature = (type, id) => val(`select id from public.approval_requests where subject_type = $1 and subject_id = $2 and action_code = 'A09' and state = 'open'`, type, id);
const answer = async (offer_id, lines, o = {}) => ({ offer_id, kind: 'decision', reference: `CL-${randomUUID().slice(0, 8)}`, received_at: now(), mandate_id: CLIENT, summary: 'Signed decision', document_id: await paper('pm', 'Client letter', 'FILE.A17'), lines, ...o });

test('CT01 and CM01: a project without its signed agreement stays closed; the contract record is verified by two people and then frozen', async () => {
  const p = await f.proposePotential(db, { name: 'No contract', client: 'Somebody' });
  await f.toPursuit(db, p.id);
  const r = await db.as('pm').cmd('project.request_activation', { project_id: p.id, pm_id: P.pm });
  assert.equal(r.ok, false);
  const base = { project_id: A.id, kind: 'client', title: 'Fountain works', counterparty: 'Lakeside Hotels', number: 'AGR-2026-014', signed_on: '2026-12-01', effective_on: '2026-12-01', currency: 'ETB', tax_basis: 'excluded', completion_on: '2027-06-30', original_value: 11500000,
    lines: [{ code: 'L1', description: 'Nozzles', location: 'North basin', unit: 'piece', quantity: 40, rate: 100000 }, { code: 'L2', description: 'Pumps', unit: 'set', quantity: 10, rate: 90000 }, { code: 'L3', description: 'Civil works', unit: 'sum', quantity: 1, rate: 6500000 }] };
  await refused('eng', 'contract.save', base, 'forbidden');
  const c = await db.as('pm').ok('contract.save', base); C = c.contract_id;
  assert.ok(await val('select agreement_id from public.com_contracts where id = $1', C));
  await refused('pm', 'contract.submit', { contract_id: C }, 'policy_hold', /add up to/);
  await db.as('pm').ok('contract.save', { ...base, contract_id: C, lines: base.lines.map((l) => (l.code === 'L3' ? { ...l, rate: 6600000 } : l)) });
  await both(await db.as('pm').ok('contract.submit', { contract_id: C }));
  assert.equal(await val('select state from public.com_contracts where id = $1', C), 'verified');
  await refused('pm', 'contract.save', { ...base, contract_id: C }, 'invalid_transition', /amendment/);
  L = Object.fromEntries((await db.q('select code, id from public.com_lines where contract_id = $1', [C])).map((x) => [x.code, x.id]));
  // representatives: the recorder does not check their own entry
  const mandate = async (name, may) => { const m = await db.as('pm').ok('mandate.save', { contract_id: C, organization: 'Lakeside Hotels', name, may, valid_from: '2026-12-01', document_id: await paper('pm', 'Authority letter', 'FILE.A06') }); await refused('pm', 'mandate.check', { mandate_id: m.mandate_id, result: 'verified' }, 'forbidden'); await db.as('rev').ok('mandate.check', { mandate_id: m.mandate_id, result: 'verified' }); return m.mandate_id; };
  CLIENT = await mandate('Commercial director', ['instruct', 'price', 'time', 'certify', 'sign']); MEASURER = await mandate('Site engineer', ['measure']);
});

test('CT04: five calendar days after 4 May 2027 end on 9 May at 17:00; the other calendars follow their own rule', async () => {
  const due = async (o, at = '2027-05-04T07:00:00Z') => {
    const t = { interval_value: 5, interval_unit: 'calendar_days', include_first: false, cutoff: '17:00', time_zone: 'Africa/Addis_Ababa', rest_days: '{}', holidays: '{}', adjustment: 'none', lead_days: 1, ref: 'X', version: 1, ...o };
    const v = await val('select app.com_due(jsonb_populate_record(null::public.com_terms, $1), $2)', JSON.stringify({ ...t, rest_days: o.rest ?? [], holidays: o.off ?? [] }), at);
    return new Date(v.due_at).toISOString();
  };
  assert.equal(await due({}), '2027-05-09T14:00:00.000Z');
  assert.equal(await due({ include_first: true }), '2027-05-08T14:00:00.000Z');
  assert.equal(await due({ interval_unit: 'working_days', calendar_name: 'Contract', rest: [6, 7] }), '2027-05-11T14:00:00.000Z');
  assert.equal(await due({ interval_unit: 'working_days', calendar_name: 'Contract', rest: [6, 7], off: ['2027-05-05'] }), '2027-05-12T14:00:00.000Z');
  assert.equal(await due({ adjustment: 'next_working', calendar_name: 'Contract', rest: [6, 7] }), '2027-05-10T14:00:00.000Z');
  assert.equal(await due({ interval_value: 48, interval_unit: 'hours' }), '2027-05-06T07:00:00.000Z');
  assert.equal(await due({ interval_value: 1, interval_unit: 'months' }, '2027-01-31T07:00:00Z'), '2027-02-28T14:00:00.000Z');
  // 23:30 in Addis Ababa on 4 May is already that local day
  assert.equal(await due({}, '2027-05-04T21:30:00Z'), '2027-05-10T14:00:00.000Z');
});

test('CT02: a verbal instruction kept on the phone arrives once, with its own times, and permits nothing', async () => {
  const id = randomUUID(); const p = { project_id: A.id, title: 'Move the control room', request: 'Put the control room on the left', person: 'Client engineer', channel: 'spoken', location: 'Zone A', happened_at: f.inDays(-2), device_at: f.inDays(-2), offline: true, fallback: 'Called the project owner' };
  const a = await db.as('pm2').cmd('event.log', p, id); assert.equal(a.ok, false); // not on this project
  const own = randomUUID(); const b = await db.as('eng').ok('event.log', p, own); const c = await db.as('eng').ok('event.log', p, own);
  assert.equal(b.event_id, c.event_id); S.spoken = b.event_id;
  const e = await db.one('select * from public.com_events where id = $1', [b.event_id]);
  assert.equal(e.offline, true); assert.ok(e.device_at < e.logged_at); assert.equal(e.instruction, 'unconfirmed');
  // a second person reports the same event: it is shown, not joined silently
  const d = await db.as('pm').ok('event.log', { ...p, offline: false }); assert.equal(d.similar.length, 1);
  await db.as('pm').ok('event.join', { event_id: d.event_id, same_as: b.event_id, note: 'Same talk' });
  await refused('pm', 'event.review', { event_id: b.event_id, contract_id: C, tags: ['change'], instruction: 'verified', owner_id: P.pm, time_effect: 'yes', cost_effect: 'yes', mandate_id: MEASURER }, 'policy_hold', /no recorded authority/);
  await refused('pm', 'event.review', { event_id: b.event_id, contract_id: C, tags: ['change'], instruction: 'verified', owner_id: P.pm, time_effect: 'yes', cost_effect: 'yes', mandate_id: CLIENT }, 'missing_evidence');
  await db.as('pm').ok('event.review', { event_id: b.event_id, contract_id: C, tags: ['change'], instruction: 'requested', owner_id: P.pm, time_effect: 'yes', cost_effect: 'yes' });
  assert.equal((await db.one('select request from public.com_events where id = $1', [b.event_id])).request, p.request);
  const v = await branch(b.event_id, 'variation'); S.unmeasured = v;
  await refused('pm', 'work.permit', { variation_id: v, route: 'agreed', package_id: A.packages[0], location: 'Zone A', scope: 'All', budget_id: BUD, ceiling: 1000, expires_on: day(5), owner_id: P.eng, keys: ['l1'] }, 'invalid_input');
  await assert.rejects(db.q('update public.com_notes set body = $1', ['x']).then(async () => { await db.as('eng').ok('event.add', { event_id: b.event_id, kind: 'fact', happened_at: now(), source: 'Site', body: 'One' }); await db.q('update public.com_notes set body = $1', ['x']); }));
});

test('CT03: two possible starting times stay unverified until another person decides, and the earlier one gives the alarm', async () => {
  const t = await db.as('pm').ok('term.save', { contract_id: C, kind: 'notice', title: 'Notice of a claim', party: 'us', clause: '20.1', page: '44', language: 'English', source_text: 'The contractor shall give notice within 28 days', meaning: 'Written notice within 28 days of knowing', domain: 'technical', owner_id: P.pm, backup_id: P.doc, trigger_event: 'We became aware', interval_value: 28, interval_unit: 'calendar_days', cutoff: '17:00', proof: 'delivery', lead_days: 3 });
  await db.decideAll(t.request_id, 'burook'); TERM = t.term_id;
  await refused('pm', 'term.save', { contract_id: C, kind: 'review', title: 'x', party: 'them', clause: '1', source_text: 'x', meaning: 'x', domain: 'technical', owner_id: P.pm, trigger_event: 'x', interval_value: 5, interval_unit: 'working_days', cutoff: '17:00' }, 'missing_fields', /office hours are not used/);
  S.event = await event();
  const k = await db.as('pm').ok('clock.start', { term_id: TERM, event_id: S.event, at: f.inDays(-3), basis: 'Site diary', second_at: f.inDays(-10), second_basis: 'First email' }); S.clock = k.clock_id;
  let row = await db.one('select * from public.com_clocks where id = $1', [k.clock_id]);
  assert.equal(row.state, 'unverified'); assert.equal(row.due_at, null); assert.ok(row.earliest_at < new Date(f.inDays(19)));
  assert.ok(await val(`select count(*)::int from public.timers where subject_id = $1 and state = 'pending'`, k.clock_id) >= 3);
  const trig = await db.q('select id, at from public.com_triggers where clock_id = $1 order by at', [k.clock_id]);
  await refused('pm', 'clock.verify', { clock_id: k.clock_id, trigger_id: trig[0].id, basis: 'mine' }, 'forbidden');
  await db.as('rev').ok('clock.verify', { clock_id: k.clock_id, trigger_id: trig[1].id, basis: 'The email did not mention the event' });
  row = await db.one('select * from public.com_clocks where id = $1', [k.clock_id]);
  assert.equal(row.state, 'running'); assert.ok(row.steps.length >= 4);
  // another possible time puts it back, with the old calculation kept
  await db.as('pm').ok('clock.trigger', { clock_id: k.clock_id, at: f.inDays(-5), basis: 'Minutes of the meeting' });
  row = await db.one('select * from public.com_clocks where id = $1', [k.clock_id]); assert.equal(row.state, 'unverified'); assert.equal(row.earlier.length, 1);
  await db.as('rev').ok('clock.verify', { clock_id: k.clock_id, trigger_id: trig[1].id, basis: 'Confirmed again' });
  // a changed rule does not move the running deadline by itself
  const before = (await db.one('select due_at from public.com_clocks where id = $1', [k.clock_id])).due_at;
  const t2 = await db.as('pm').ok('term.save', { term_id: TERM, kind: 'notice', title: 'Notice of a claim', party: 'us', clause: '20.1', source_text: 'within 21 days', meaning: 'Written notice within 21 days', domain: 'technical', owner_id: P.pm, trigger_event: 'We became aware', interval_value: 21, interval_unit: 'calendar_days', cutoff: '17:00' });
  await db.decideAll(t2.request_id, 'burook');
  row = await db.one('select * from public.com_clocks where id = $1', [k.clock_id]); assert.deepEqual(row.due_at, before); assert.ok(row.recheck);
  await db.as('rev').ok('clock.verify', { clock_id: k.clock_id, trigger_id: trig[1].id, basis: 'The new rule applies' });
  row = await db.one('select * from public.com_clocks where id = $1', [k.clock_id]); assert.ok(row.due_at < before); assert.equal(row.term_id, t2.term_id); TERM = t2.term_id;
});

test('CT05 and CT06: a notice goes out before any price exists, and one failed recipient keeps it open', async () => {
  await refused('pm', 'clock.done', { clock_id: S.clock, done_at: now(), note: 'x' }, 'policy_hold', /notice/i);
  const n = await db.as('doc').ok('notice.save', { clock_id: S.clock, kind: 'first', title: 'Added nozzles, north basin', facts: 'The client asked for twelve more nozzles.', unknown: 'The cost and days are being checked.', document_id: await paper('doc', 'Notice letter', 'FILE.A06'), recipients: [{ name: 'Client office', address: 'Bole road', channel: 'Courier' }, { name: 'Client engineer', address: 'Site office', channel: 'Hand delivery' }] });
  const send = async (name, o = {}) => ({ recipient_id: await val('select id from public.com_recipients where notice_id = $1 and name = $2', n.notice_id, name), channel: name === 'Client office' ? 'Courier' : 'Hand delivery', reference: 'R1', sent_at: now(), result: 'sent', ...o });
  await refused('doc', 'proof.send', await send('Client office'), 'policy_hold', /not signed/);
  const r = await db.as('doc').ok('notice.submit', { notice_id: n.notice_id });
  assert.equal((await db.decide((await db.gates(r.request_id))[0].id, 'burook')).ok, false); // no signing mandate
  await db.decideAll(r.request_id, 'sign');
  assert.equal(await val(`select count(*)::int from public.com_variations where event_id = $1`, S.event), 0);
  const a = await db.as('doc').ok('proof.send', await send('Client office'));
  await db.as('doc').ok('proof.send', await send('Client engineer', { result: 'failed', note: 'Office closed' }));
  await db.as('doc').ok('proof.record', { dispatch_id: a.dispatch_id, delivered_at: now(), document_id: await paper('doc', 'Courier receipt', 'FILE.A06') });
  await refused('doc', 'proof.check', { recipient_id: (await send('Client office')).recipient_id, note: 'ok' }, 'forbidden');
  await db.as('rev').ok('proof.check', { recipient_id: (await send('Client office')).recipient_id, note: 'Signed receipt seen' });
  assert.equal(await val('select state from public.com_notices where id = $1', n.notice_id), 'signed'); assert.equal(await val('select state from public.com_clocks where id = $1', S.clock), 'running');
  await refused('rev', 'proof.check', { recipient_id: (await send('Client engineer')).recipient_id, note: 'ok' }, 'missing_evidence');
  // an email does not replace the delivery the contract asks for
  const mail = await db.as('doc').ok('proof.send', await send('Client engineer', { channel: 'Email' })); await db.as('doc').ok('proof.record', { dispatch_id: mail.dispatch_id, delivered_at: now(), document_id: await paper('doc', 'Mail', 'FILE.A06') });
  await refused('rev', 'proof.check', { recipient_id: (await send('Client engineer')).recipient_id, note: 'ok' }, 'missing_evidence');
  const b = await db.as('doc').ok('proof.send', await send('Client engineer', { reference: 'R2' })); await db.as('doc').ok('proof.record', { dispatch_id: b.dispatch_id, delivered_at: now(), document_id: await paper('doc', 'Signed copy', 'FILE.A06') });
  await db.as('rev').ok('proof.check', { recipient_id: (await send('Client engineer')).recipient_id, note: 'Signed copy seen' });
  assert.equal(await val('select state from public.com_notices where id = $1', n.notice_id), 'served'); assert.equal(await val('select state from public.com_clocks where id = $1', S.clock), 'done');
  assert.equal(await val('select count(*)::int from public.com_dispatches d join public.com_recipients x on x.id = d.recipient_id where x.notice_id = $1', n.notice_id), 4);
});

test('CT07: the new quantity counts from what was approved before: 60 − 40 − 8 = 12', async () => {
  const first = await branch(await event({ title: 'Eight more nozzles' }), 'variation');
  const m1 = await measure(first, [{ line_id: L.L1, quantity: 48 }]); assert.equal(Number(m1.lines.L1.difference), 8);
  await value(first, [{ measure_line_id: m1.lines.L1.id, basis: 'existing', source: 'Contract rate' }]);
  const o = await submit('pm', { variation_id: first }); assert.equal(Number(o.offered), 800000);
  S.answer = await answer(o.offer_id, [{ offer_line_id: o.lines.l1.id, accepted: 800000 }]);
  await both(await db.as('pm').ok('reply.save', S.answer));
  assert.equal(Number(await val('select app.com_quantity($1)', L.L1)), 48); assert.equal((await position()).current, 12300000);
  // the same answer again is refused
  await refused('pm', 'reply.save', S.answer, 'duplicate');
  S.v = await branch(S.event, 'variation');
  S.m = await measure(S.v, [{ line_id: L.L1, quantity: 60, requested_quantity: 60, joint_quantity: 60 }, { line_id: L.L2, quantity: 8 }, { code: 'V02', description: 'Light rings', unit: 'set', quantity: 2 }, { code: 'V03', description: 'Controller', unit: 'set', quantity: 1 }], { check: false });
  assert.equal(Number(S.m.lines.L1.difference), 12); assert.equal(Number(S.m.lines.L1.earlier_quantity), 8);
  await refused('eng', 'variation.measure', { variation_id: S.v, method: 'x', measured_on: day(0), participants: 'x', document_id: await paper('eng'), lines: [{ line_id: L.L1, quantity: 60, unit: 'metre' }] }, 'invalid_input', /measured in/);
  assert.equal((await db.decide((await db.gates(S.m.request_id))[0].id, 'eng')).ok, false);
  await db.decideAll(S.m.request_id, 'rev');
});

test('CT08: a signed quantity sheet approves no price, no work and no payment', async () => {
  const before = await position();
  await refused('pm', 'submission.save', { variation_id: S.v, respond_by: day(5), owner_id: P.pm, contents: 'x', document_id: await paper('pm'), recipients: to }, 'policy_hold', /value/);
  await refused('pm', 'work.permit', { variation_id: S.v, route: 'agreed', package_id: A.packages[0], location: 'Zone A', scope: 'Nozzles', budget_id: BUD, ceiling: 1000, expires_on: day(5), owner_id: P.eng, keys: ['l1'] }, 'policy_hold', /not accepted/);
  assert.deepEqual(await position(), before);
});

test('CT09, CT10 and CT21: the 18% concession gives 6,019,200, rounds exactly and stays hidden from the engineer', async () => {
  const m = S.m.lines; const lines = [{ measure_line_id: m.L1.id, basis: 'comparable', source_line_id: L.L1, adjustment: 260000, source: 'Larger model, supplier quote' }, { measure_line_id: m.L2.id, basis: 'existing', source: 'Contract rate' }, { measure_line_id: m.V02.id, basis: 'resource', parts: [{ group: 'materials', what: 'Rings', quantity: 1, unit_cost: 1000000 }, { group: 'labor', what: 'Fitting', quantity: 16, unit_cost: 5000 }], source: 'Built up' }];
  // an unknown rate is not zero
  const open = await value(S.v, [...lines, { measure_line_id: m.V03.id, basis: 'unresolved', owner_id: P.eng, source: 'Quote missing' }]); assert.equal(open.open_lines, 1); assert.ok(!open.request_id);
  await refused('pm', 'submission.save', { variation_id: S.v, respond_by: day(5), owner_id: P.pm, contents: 'x', document_id: await paper('pm'), recipients: to }, 'policy_hold', /not zero/);
  const w = await value(S.v, [...lines, { measure_line_id: m.V03.id, basis: 'new', rate: 1080000, source: 'Quote 881' }]); S.value = w.value_id;
  const row = await db.one('select * from public.com_values where id = $1', [w.value_id]); assert.equal(Number(row.additions), 7560000); assert.equal(Number(row.omissions), 180000);
  const vl = Object.fromEntries((await db.q('select l.id, a.code from public.com_value_lines l join public.com_measure_lines a on a.id = l.measure_line_id where l.value_id = $1', [w.value_id])).map((x) => [x.code, x.id]));
  await refused('eng', 'variation.estimate', { value_id: w.value_id, amount: 1, note: 'x' }, 'forbidden'); await db.as('acc').ok('variation.estimate', { value_id: w.value_id, amount: 6200000, note: 'Cost plan' });
  const ask = { value_id: w.value_id, kind: 'percent', percent: 18, rationale: 'Secret margin reason', expires_on: day(20), partial_ok: true };
  await refused('pm', 'concession.save', { ...ask, line_ids: [vl.L1] }, 'forbidden');
  await refused('samuel', 'concession.save', { ...ask, line_ids: [vl.L1, vl.L2] }, 'invalid_input', /full credit/);
  const g = await db.as('samuel').ok('concession.save', { ...ask, line_ids: [vl.L1, vl.V02, vl.V03] }); assert.equal(Number(g.amount), 1360800); S.concession = g.concession_id;
  assert.equal((await db.decide((await db.gates(g.request_id))[0].id, 'samuel')).ok, false);
  const req = await db.request(g.request_id); assert.match(req.title, /BELOW COST/);
  await db.decideAll(g.request_id, 'burook');
  assert.deepEqual((await db.q('select q.amount from public.com_concession_lines q join public.com_value_lines l on l.id = q.value_line_id join public.com_measure_lines a on a.id = l.measure_line_id where q.concession_id = $1 order by a.code', [g.concession_id])).map((x) => Number(x.amount)), [777600, 388800, 194400]);
  assert.equal(Number(await val('select sum(x) from unnest(app.split_amount(100, array[1, 1, 1]::numeric[])) x')), 100);
  // the engineer sees quantities only
  const eng = JSON.stringify([await db.as('eng').rpc('get_com_variation', [S.v]), await db.as('eng').rpc('search', ['Secret margin']), await db.as('eng').rpc('get_approval', [g.request_id]), await db.as('eng').rpc('com_page', ['com_concession', g.concession_id]), await db.as('eng').rpc('get_com_contract', [C]), await db.as('eng').rpc('dashboard')]);
  assert.ok(!/Secret margin|1360800|1,360,800|6200000|7560000|11500000/.test(eng));
  const pm = await db.as('pm').rpc('get_com_variation', [S.v]); assert.ok(!JSON.stringify(pm).includes('Secret margin')); assert.ok(!('est_cost' in pm.values[0])); assert.equal(pm.usable.length, 1);
  assert.equal((await db.as('samuel').rpc('get_com_variation', [S.v])).values[0].est_cost, 6200000);
  for (const t of ['com_values', 'com_concessions', 'com_offers', 'com_events']) await assert.rejects(db.as('eng').q(`select * from public.${t}`));
  S.offer = await submit('pm', { variation_id: S.v, concession_id: g.concession_id }, { sign: false, send: false }); assert.equal(Number(S.offer.offered), 6019200); assert.equal(Number(S.offer.lines.l2.offered), -180000);
  const rid = await val('select id from public.com_recipients where offer_id = $1', S.offer.offer_id);
  await refused('doc', 'proof.send', { recipient_id: rid, channel: 'Courier', reference: '2', sent_at: now(), result: 'sent' }, 'policy_hold');
  assert.equal((await db.decide((await db.gates(await signature('com_offer', S.offer.offer_id)))[0].id, 'burook')).ok, false);
  await db.decideAll(await signature('com_offer', S.offer.offer_id), 'sign');
  await db.as('doc').ok('proof.send', { recipient_id: rid, channel: 'Courier', reference: '2', sent_at: now(), result: 'sent' });
});

test('CT11: everything but V03 is accepted: 5,133,600 accepted, 885,600 pending', async () => {
  const l = S.offer.lines; const lines = [{ offer_line_id: l.l1.id, accepted: 3542400 }, { offer_line_id: l.l2.id, accepted: -180000 }, { offer_line_id: l.v02.id, accepted: 1771200 }]; const before = (await position()).current;
  await refused('pm', 'reply.save', await answer(S.offer.offer_id, lines, { mandate_id: MEASURER }), 'policy_hold', /approve a price/);
  await refused('pm', 'reply.save', await answer(S.offer.offer_id, lines, { conditions: 'Finish by May' }), 'policy_hold', /counteroffer/);
  // a counteroffer changes nothing
  await db.as('pm').ok('reply.save', await answer(S.offer.offer_id, [], { kind: 'counteroffer', summary: 'They offer 5 million' })); assert.equal((await position()).current, before);
  const r = await db.as('pm').ok('reply.save', await answer(S.offer.offer_id, lines)); assert.equal((await position()).current, before);
  await both(r);
  const p = await position(); assert.equal(p.current, before + 5133600); assert.equal(p.undecided, 885600); assert.equal(p.accepted, 800000 + 5133600);
  // Vol 13 RT13: the figure K12 shows the open part only, and no certificate or receipt follows from it
  const k12 = await db.q(`select * from app.metric_rows('K12', app.business_date(), app.business_date()) where id = $1`, [S.offer.offer_id]);
  assert.deepEqual(k12.map((x) => [Number(x.num), x.unit]), [[885600, 'ETB']]); assert.equal(await val('select count(*)::int from public.com_receipts'), 0);
  assert.equal(Number(await val('select app.com_quantity($1)', L.L1)), 60); assert.equal(Number(await val('select app.com_quantity($1)', L.L2)), 8);
  assert.equal(Number(await val(`select app.com_quantity(id) from public.com_lines where contract_id = $1 and code = 'V02'`, C)), 2);
  // Vol 14 AT16: the assistant names offered, accepted and undecided, says that accepted is not paid, and gives the engineer no amount
  const ref = await val('select ref from public.com_variations where id = $1', S.v), said = async (who) => (await db.as(who).rpc('get_answer', [(await db.as(who).ok('assist.ask', { question: `What is the state of variation ${ref}?`, project_id: A.id })).answer_id])).claims.map((c) => c.text).join(' | ');
  const boss = await said('samuel'); assert.match(boss, /offered 6,019,200, accepted 5,133,600, undecided 885,600 ETB/); assert.match(boss, /Accepted is not paid\. No verified receipt/); assert.ok(!/\d{3},\d{3}/.test(await said('eng')));
  // the branch cannot be closed over a pending amount
  await refused('pm', 'branch.close', { branch_id: await val('select branch_id from public.com_variations where id = $1', S.v), outcome: 'x' }, 'policy_hold', /not decided/);
});

test('a new revision asks only for the rest, and an answer to the old one is refused', async () => {
  const o = await submit('pm', { variation_id: S.v, concession_id: S.concession }); assert.deepEqual(Object.keys(o.lines), ['v03']); assert.equal(Number(o.offered), 885600);
  const p = await position(); assert.equal(p.undecided, 885600); assert.equal(p.sought, 800000 + 5133600 + 885600);
  await refused('pm', 'reply.save', await answer(S.offer.offer_id, [{ offer_line_id: S.offer.lines.v03.id, accepted: 885600 }]), 'stale_version');
  // disputed, then partly given up
  await db.decideAll((await db.as('pm').ok('reply.save', await answer(o.offer_id, [{ offer_line_id: o.lines.v03.id, rejected: 885600, contested: true }]))).request_id, 'burook', 'samuel');
  assert.equal((await position()).contested, 885600); S.v03 = o.lines.v03.id;
});

test('a concession for the whole offer does not hold for a part', async () => {
  const v = await branch(await event({ title: 'Two valves' }), 'variation'); const m = await measure(v, [{ code: 'X1', description: 'Valve A', unit: 'piece', quantity: 1 }, { code: 'X2', description: 'Valve B', unit: 'piece', quantity: 1 }]);
  const w = await value(v, ['X1', 'X2'].map((c) => ({ measure_line_id: m.lines[c].id, basis: 'new', rate: 1000, source: 'Quote' }))); const ids = (await db.q('select id from public.com_value_lines where value_id = $1', [w.value_id])).map((x) => x.id);
  const g = await db.as('samuel').ok('concession.save', { value_id: w.value_id, kind: 'fixed', amount: 100.01, rationale: 'Goodwill', expires_on: day(20), line_ids: ids }); await db.decideAll(g.request_id, 'burook');
  const o = await submit('pm', { variation_id: v, concession_id: g.concession_id }); assert.equal(Number(o.offered), 1899.99);
  await refused('pm', 'reply.save', await answer(o.offer_id, [{ offer_line_id: o.lines.x1.id, accepted: Number(o.lines.x1.offered) }]), 'policy_hold', /whole offer/);
  await db.decideAll((await db.as('pm').ok('reply.save', await answer(o.offer_id, Object.values(o.lines).map((l) => ({ offer_line_id: l.id, withdrawn: Number(l.offered) })), { kind: 'withdrawal' }))).request_id, 'samuel');
  await db.as('pm').ok('branch.close', { branch_id: await val('select branch_id from public.com_variations where id = $1', v), outcome: 'Given up' });
});

test('a built-up rate is the sum of its parts, and a line without parts is refused', async () => {
  const e = await event({ title: 'Control panel for the lights' }); const v = await branch(e, 'variation');
  const m = await measure(v, [{ code: 'V90', description: 'Light panel', unit: 'set', quantity: 2 }]);
  const lines = [{ measure_line_id: m.lines.V90.id, basis: 'resource', source: 'Quote and labour rates' }]; const o = { variation_id: v, effective_on: day(0), lines };
  await refused('pm', 'variation.value', o);
  const w = await db.as('pm').ok('variation.value', { ...o, parts: [{ measure_line_id: m.lines.V90.id, group: 'materials', what: 'Panel', quantity: 1, unit_cost: 180000 }, { measure_line_id: m.lines.V90.id, group: 'labor', what: 'Electrician days', quantity: 6, unit_cost: 2500 }] });
  const l = await db.one('select rate, amount from public.com_value_lines where value_id = $1', [w.value_id]);
  assert.deepEqual([Number(l.rate), Number(l.amount)], [195000, 390000]);
  const seen = await db.as('samuel').rpc('get_com_variation', [v]); assert.equal(seen.values[0].lines[0].parts.length, 2);
});

test('CT12: one signed amendment counts once, however often it is sent', async () => {
  const before = await position(); const p = { contract_id: C, number: 'Amendment 1', signed_on: day(-1), effective_on: day(0), changes: 'Taxes clarified', value_change: 50000, document_id: await paper('pm', 'Amendment', 'FILE.A03') };
  const id = randomUUID(); const r = await db.as('pm').ok('contract.amend', p, id); assert.equal((await db.as('pm').ok('contract.amend', p, id)).amendment_id, r.amendment_id);
  const g = await db.gates(r.request_id); await both(r); assert.equal((await db.decide(g[0].id, 'burook')).ok, false);
  await refused('pm', 'contract.amend', { ...p, number: ' amendment 1 ' }, 'duplicate'); assert.equal((await position()).current, before.current + 50000);
  assert.equal(await val(`select count(*)::int from public.com_postings where source_type = 'com_amendment'`), 1); assert.equal(Number(await val('select original_value from public.com_contracts where id = $1', C)), 11500000);
  await assert.rejects(db.q('update public.com_postings set amount = 0'));
});

test('CT13: work is permitted for named lines in Zone A only, and nothing starts without a price unless management opened that route', async () => {
  const p = { variation_id: S.v, route: 'agreed', package_id: A.packages[0], location: 'Zone A', scope: 'Fit the nozzles', budget_id: BUD, ceiling: 1000000, expires_on: day(5), owner_id: P.eng, keys: ['l1'] };
  await refused('eng', 'work.permit', p, 'forbidden'); await refused('pm', 'work.permit', { ...p, package_id: A.packages[1] }, 'policy_hold', /not released/); await refused('pm', 'work.permit', { ...p, ceiling: 99999999 }, 'policy_hold', /budget/); await refused('pm', 'work.permit', { ...p, keys: ['l1', 'v03'] }, 'policy_hold', /V03/);
  await db.as('pm').ok('work.permit', p); const t = await db.as('eng').rpc('get_project_contracts', [A.id]);
  assert.deepEqual([t.permits.length, t.permits[0].location, t.permits[0].lines], [1, 'Zone A', ['L1']]); assert.ok(!('ceiling' in t.permits[0]));
  const open = { ...p, route: 'price_open', keys: ['v03'], location: 'Zone B', risk: 'The client may refuse the price' };
  await refused('pm', 'work.permit', open, 'policy_hold', /not allowed/);
  await db.q(`update public.policy_settings set value = 'true' where key = 'commercial.work_before_price'`); await refused('pm', 'work.permit', open, 'policy_hold', /not verified/);
  await db.as('pm').ok('event.review', { event_id: S.event, contract_id: C, tags: ['change'], instruction: 'verified', mandate_id: CLIENT, owner_id: P.pm, time_effect: 'yes', cost_effect: 'yes' });
  const before = await position(); const r = await db.as('pm').ok('work.permit', open); await db.decideAll(r.request_id, 'burook', 'samuel'); assert.deepEqual(await position(), before);
  await db.as('pm').ok('work.end', { permit_id: r.permit_id, note: 'Not needed' }); await db.q(`update public.policy_settings set value = 'false' where key = 'commercial.work_before_price'`);
});

test('CT14, CT16 and worked example 2: 8 − 3 − 2 = 3 days, 2 approved and 1 pending, while the cost stays open', async () => {
  const k = await branch(S.event, 'time'); S.time = k; const cost = await branch(S.event, 'cost', { clause: '20.2' }); S.cost = cost;
  const a = async (o = {}) => ({ claim_id: k, cutoff_on: day(0), schedule: 'Baseline 1', milestone: 'Handover', from_on: day(-9), to_on: day(-1), cause: 'Late access', local_days: 8, allowance_days: 3, recovered_days: 2, requested_days: 3, day_unit: 'calendar', method: 'Compared with the approved schedule', document_id: await paper('eng', 'Analysis', 'FILE.A36'), ...o });
  await refused('eng', 'claim.time', await a({ requested_days: 8 }), 'missing_fields', /differ/); const r = await db.as('eng').ok('claim.time', await a()); assert.equal(r.impact_days, 3);
  const o = await submit('pm', { claim_id: k }); assert.equal(Number(o.offered), 3); const money = await position(); const end = await val('select app.com_completion($1)', C);
  await db.decideAll((await db.as('pm').ok('reply.save', await answer(o.offer_id, [{ offer_line_id: o.lines.days.id, accepted: 2 }]))).request_id, 'burook');
  const t = await val('select app.com_time($1)', C); assert.deepEqual([t.days, t.accepted, t.undecided], [2, 2, 1]); assert.equal(Math.round((await val('select app.com_completion($1)', C) - end) / 86400000), 2);
  assert.deepEqual(await position(), money); assert.equal(await val('select state from public.com_claims where id = $1', cost), 'open');
  // the second delay of the same weeks is not added up
  const other = await branch(await event({ title: 'Power failure' }), 'time');
  await refused('eng', 'claim.time', await a({ claim_id: other }), 'policy_hold', /overlaps/); await db.as('eng').ok('claim.time', await a({ claim_id: other, overlap_note: 'Only days outside the first delay' })); assert.equal((await val('select app.com_time($1)', C)).days, 2);
  await db.as('pm').ok('branch.close', { branch_id: await val('select branch_id from public.com_claims where id = $1', other), outcome: 'Not pursued' });
});

test('CT15: 130,000 gross is 115,000 after the 15,000 a change already recovers', async () => {
  const src = async (what, amount, record_no) => (await db.as('acc').ok('source.save', { project_id: A.id, cost_group: 'equipment', what, record_no, from_on: day(-9), to_on: day(-1), stage: 'actual', amount, currency: 'ETB', document_id: await paper('acc', what, 'FILE.A17') })).source_id;
  const s1 = await src('Crane waiting', 90000, 'INV-1'), s2 = await src('Site team', 40000, 'TS-4'); await refused('acc', 'source.save', { project_id: A.id, cost_group: 'labor', what: 'site team', record_no: 'ts-4', from_on: day(-9), to_on: day(-1), stage: 'actual', amount: 40000, currency: 'ETB', document_id: await paper('acc') }, 'duplicate');
  await db.as('acc').ok('source.use', { source_id: s2, variation_id: S.v, amount: 15000, note: 'In the price of V02' });
  const lines = [{ source_id: s1, amount: 90000, basis: 'Invoice' }, { source_id: s2, amount: 40000, basis: 'Time sheets' }]; const r = await db.as('acc').ok('claim.cost', { claim_id: S.cost, lines }); assert.deepEqual([Number(r.gross), Number(r.supported)], [130000, 115000]);
  await refused('acc', 'source.use', { source_id: s1, variation_id: S.v, amount: 1 }, 'policy_hold', /already recovered/);
  const o = await submit('acc', { claim_id: S.cost }); assert.equal(Number(o.offered), 115000); assert.equal((await position()).undecided, 115000);
  const c = await db.as('acc').ok('source.reduce', { source_id: s1, reduced: 10000, note: 'Supplier credit', document_id: await paper('acc', 'Credit', 'FILE.A17') }); assert.equal(c.affected, 1); assert.equal(await val(`select count(*)::int from public.exceptions where dedupe_key = $1 and state = 'open'`, `com-over:${s1}`), 1);
  assert.equal(Number((await db.as('acc').ok('claim.cost', { claim_id: S.cost, lines })).supported), 105000); assert.equal(await val(`select count(*)::int from public.exceptions where dedupe_key = $1 and state = 'open'`, `com-over:${s1}`), 0);
  const o2 = await submit('acc', { claim_id: S.cost }); assert.equal(Number(o2.offered), 105000); assert.equal((await position()).undecided, 105000); S.costOffer = o2;
});

test('CT17 and CT18: 1,200,000 gross is 940,000 net, 240,000 stays open, and an application is not a payment', async () => {
  let n = 0;
  const cert = async (kind, total, o = {}) => {
    const a = await db.as('acc').ok('certificate.prepare', { contract_id: C, kind, period: `Month ${++n}`, basis: 'Measured work', applied_total: total, document_id: await paper('acc', 'Application', 'FILE.A11') }); await db.decideAll(a.request_id, 'pm', 'samuel');
    await db.as('acc').ok('certificate.sent', { cert_id: a.cert_id, applied_on: day(0), reference: `APP-${n}`, expected_on: day(14) }); if (o.stop) return a;
    const r = await db.as('acc').ok('certificate.record', { cert_id: a.cert_id, certificate_no: `C-${n}`, certified_on: day(0), certified_total: total, mandate_id: CLIENT, document_id: await paper('acc', 'Certificate', 'FILE.A11'), ...o }); await db.decideAll(r.request_id, 'samuel'); return { ...a, net: Number(r.net) };
  };
  const pay = async (cert_id, amount, bank_ref, shares = [{ cert_id, amount }]) => { const r = await db.as('acc').ok('receipt.record', { contract_id: C, amount, received_on: day(0), bank_ref, payer: 'Lakeside Hotels', document_id: await paper('acc', 'Bank proof', 'FILE.A11'), shares }); await db.decideAll(r.request_id, 'samuel'); return r.receipt_id; };
  const adv = await cert('advance', 1000000); await pay(adv.cert_id, 1000000, 'BANK-1'); assert.equal((await position()).advance_open, 1000000);
  const one = await cert('interim', 3600000); await pay(one.cert_id, 3600000, 'BANK-2');
  await refused('acc', 'certificate.prepare', { contract_id: C, kind: 'interim', period: 'x', basis: 'x', applied_total: 99000000, document_id: await paper('acc') }, 'policy_hold', /above the current/);
  const two = await cert('interim', 4800000, { recovery: 200000, retention: 60000 }); assert.equal(two.net, 940000);
  const r = await pay(two.cert_id, 700000, 'BANK-3'); assert.equal(Number(await val('select app.com_cert_open($1)', two.cert_id)), 240000); let p = await position(); assert.deepEqual([p.certified, p.unpaid, p.retention_open, p.advance_open], [4800000, 240000, 60000, 800000]);
  await refused('acc', 'receipt.record', { contract_id: C, amount: 700000, received_on: day(0), bank_ref: 'bank-3', payer: 'x', document_id: await paper('acc') }, 'duplicate');
  // the bank takes it back: the whole net is open again
  await db.as('samuel').ok('receipt.return', { receipt_id: r, note: 'Cheque returned', document_id: await paper('samuel', 'Bank message', 'FILE.A11') }); assert.equal(Number(await val('select app.com_cert_open($1)', two.cert_id)), 940000);
  const later = await pay(two.cert_id, 1000000, 'BANK-4', []); assert.equal((await position()).unmatched, 1000000); const s = await db.as('acc').ok('receipt.assign', { receipt_id: later, shares: [{ cert_id: two.cert_id, amount: 940000 }] }); await db.decideAll(s.request_id, 'samuel'); p = await position(); assert.deepEqual([p.unpaid, p.unmatched], [0, 60000]);
  // retention: planned, asked for, still withheld
  const sec = await db.as('acc').ok('security.save', { contract_id: C, kind: 'retention', title: 'Retention, first half', amount: 60000, condition: 'Handover accepted', due_on: day(100), owner_id: P.acc }); await db.decideAll(sec.request_id, 'samuel'); S.retention = sec.security_id;
  S.ret = await cert('retention', 60000, { stop: true }); assert.equal((await position()).retention_open, 60000);
  await refused('acc', 'security.close', { security_id: sec.security_id, result: 'released', note: 'Asked for', document_id: await paper('acc') }, 'policy_hold', /not a payment/);
});

test('CT19: moving the completion date asks for a check of the guarantee and leaves its own date alone', async () => {
  const s = await db.as('acc').ok('security.save', { contract_id: C, kind: 'performance_guarantee', title: 'Performance guarantee', number: 'G-77', issuer: 'Awash Bank', beneficiary: 'Lakeside Hotels', amount: 1150000, expires_on: '2027-07-05', condition: 'Returned after acceptance', owner_id: P.acc, document_id: await paper('acc', 'Guarantee', 'FILE.A04') }); await db.decideAll(s.request_id, 'samuel'); S.guarantee = s.security_id;
  await both(await db.as('pm').ok('contract.amend', { contract_id: C, number: 'Amendment 2', signed_on: day(0), effective_on: day(0), changes: 'New completion', days_change: 30, document_id: await paper('pm', 'Amendment 2', 'FILE.A03') }));
  const x = await db.one('select expires_on::text e, review_reason r, state from public.com_securities where id = $1', [s.security_id]); assert.equal(x.e, '2027-07-05'); assert.match(x.r, /before the new completion/); assert.equal(x.state, 'live');
  assert.equal((await db.one('select completion_on::text d from public.com_contracts where id = $1', [C])).d, '2027-06-30');
});

test('CT20: a decision goes to whoever holds the authority at that moment, and never to both sides in one person', async () => {
  const v = await branch(await event({ title: 'One lamp' }), 'variation'); const m = await measure(v, [{ code: 'Y1', description: 'Lamp', unit: 'piece', quantity: 1 }]); const w = await value(v, [{ measure_line_id: m.lines.Y1.id, basis: 'new', rate: 500, source: 'Quote' }], false);
  const g = await db.gates(w.request_id); const fin = g.find((x) => x.requirement === 'FIN'); const tec = g.find((x) => x.requirement === 'TEC'); assert.equal((await db.decide(tec.id, 'burook')).ok, true);
  const c = await db.val('select app.gate_check($1, $2)', [fin.id, P.burook]); assert.match(String(c), /^\(f/);
  const other = await db.as('burook').cmd('approval.decide', { gate_id: fin.id, expected_revision: 1, outcome: 'approve' }); assert.equal(other.ok, false); assert.equal((await db.decide(fin.id, 'samuel')).ok, true); S.lamp = v;
});

test('CM15: a settlement needs both signatures, settles exactly its lines and gives up their rest once', async () => {
  const before = await position(); const days = await val(`select l.id from public.com_offer_lines l join public.com_offers f on f.id = l.offer_id where f.claim_id = $1 and f.state = 'answered'`, S.time);
  const costs = Object.values(S.costOffer.lines);
  const s = await db.as('pm').ok('settle.propose', { contract_id: C, title: 'Year end', included: 'V03, waiting cost, last day', excluded: 'Defects and service duties', payment_terms: 'With the next certificate', document_id: await paper('pm', 'Draft settlement', 'FILE.A18'), lines: [{ offer_line_id: S.v03, accepted: 500000 }, { offer_line_id: days, accepted: 0 }, ...costs.map((l) => ({ offer_line_id: l.id, accepted: Number(l.offered) }))] });
  await db.decideAll(s.request_id, 'burook'); await refused('pm', 'settle.signed', { settlement_id: s.settlement_id, signed_on: day(0), mandate_id: CLIENT, document_id: await paper('pm') }, 'invalid_transition');
  await db.decideAll(await signature('com_settlement', s.settlement_id), 'sign'); assert.deepEqual(await position(), before);
  await refused('pm', 'settle.signed', { settlement_id: s.settlement_id, signed_on: day(0), mandate_id: MEASURER, document_id: await paper('pm') }, 'policy_hold');
  await both(await db.as('pm').ok('settle.signed', { settlement_id: s.settlement_id, signed_on: day(0), mandate_id: CLIENT, document_id: await paper('pm', 'Signed settlement', 'FILE.A18') }));
  const p = await position(); assert.equal(p.current, before.current + 500000 + 105000); assert.deepEqual([p.undecided, p.contested, p.withdrawn], [0, 0, before.withdrawn + 385600]); assert.equal((await val('select app.com_time($1)', C)).undecided, 0);
});

test('CT22: a project does not close over open events, money or a missing final account', async () => {
  const blockers = await db.as('pm').rpc('get_project_contracts', [A.id]); assert.ok(blockers.blockers.length >= 4);
  await refused('pm', 'project.request_close', { project_id: A.id }, 'policy_hold', /The contract is not settled/); await refused('acc', 'account.prepare', { contract_id: C, note: 'x', suppliers: 'x', document_id: await paper('acc') }, 'policy_hold'); await refused('pm', 'contract.close', { contract_id: C, note: 'x' }, 'policy_hold');
  // a project without a contract record keeps its earlier rules
  assert.deepEqual(await val('select app.com_blockers($1)', B.id), []);
});

test('timers warn and never decide; a paused project still takes notices and events', async () => {
  const e = await event({ title: 'Access closed' }); const k = await db.as('pm').ok('clock.start', { term_id: TERM, event_id: e, at: f.inDays(-40), basis: 'Diary' });
  await db.q(`select app.fire_timer(t) from public.timers t where subject_id = $1 and stage = 'overdue' and state = 'pending'`, [k.clock_id]);
  assert.ok(await val(`select count(*)::int from public.inbox_items where subject_id = $1 and kind = 'escalation'`, k.clock_id) >= 3); assert.equal(await val('select state from public.com_clocks where id = $1', k.clock_id), 'unverified');
  const seen = (await db.as('pm').rpc('contracts_overview', ['now'])).clocks.find((x) => x.id === k.clock_id); assert.equal(seen.missed, true);
  await refused('pm', 'clock.end', { clock_id: k.clock_id, note: 'x' }, 'forbidden');
  for (const who of ['burook', 'samuel', 'pm', 'eng', 'emp', 'rev', 'doc', 'acc', 'sign']) { const w = await db.as(who).rpc('my_work'); assert.ok(Array.isArray(w.next)); for (const v of ['now', 'events', 'contracts', 'money']) await db.as(who).rpc('contracts_overview', [v]); }
  assert.ok((await db.as('rev').rpc('my_work')).next.some((x) => x.type === 'com_clock'));
  // pages of every kind open for the people of the project, and only for them
  const cert = await val('select id from public.com_certs limit 1');
  for (const who of ['pm', 'acc', 'samuel']) for (const [fn, id] of [['get_com_contract', C], ['get_com_event', S.event], ['get_com_clock', S.clock], ['get_com_variation', S.v], ['get_com_claim', S.cost], ['get_com_cert', cert]]) assert.ok(await db.as(who).rpc(fn, [id]), `${who} ${fn}`);
  for (const [fn, id] of [['get_com_contract', C], ['get_com_event', S.event], ['get_com_claim', S.cost], ['get_com_cert', cert]]) assert.equal(await db.as('pm2').rpc(fn, [id]), null);
  const rep = await val('select app.build_project_report($1, app.business_date(), now())', A.id); assert.ok(rep.contracts.open_events >= 3); assert.ok(!/ETB|11500000/.test(JSON.stringify(rep.contracts)));
});

test('CM16: a settled contract gets its final account, a returned application is replaced, and retention keeps the record open until it is paid', async () => {
  const pb = (title, cls = 'FILE.A11') => paper('acc', title, cls, B.id);
  const c = await db.as('pm2').ok('contract.save', { project_id: B.id, kind: 'client', title: 'Screens', counterparty: 'Airport Group', number: 'AP-1', signed_on: '2026-12-01', effective_on: '2026-12-01', currency: 'ETB', tax_basis: 'excluded', original_value: 11500000 }); const id = c.contract_id;
  await both(await db.as('pm2').ok('contract.submit', { contract_id: id }));
  const m = await db.as('pm2').ok('mandate.save', { contract_id: id, organization: 'Airport Group', name: 'Consultant', may: ['certify'], valid_from: '2026-12-01', document_id: await paper('pm2', 'Authority', 'FILE.A06', B.id) }); await db.as('rev').ok('mandate.check', { mandate_id: m.mandate_id, result: 'verified' });
  const ask = async () => ({ contract_id: id, kind: 'final', period: 'All', basis: 'Handover', applied_total: 11500000, document_id: await pb('Application') });
  const a = await db.as('acc').ok('certificate.prepare', await ask()); await db.decide((await db.gates(a.request_id))[0].id, 'pm2', 'return'); assert.equal(await val('select state from public.com_certs where id = $1', a.cert_id), 'returned');
  const b = await db.as('acc').ok('certificate.prepare', await ask()); await db.decideAll(b.request_id, 'pm2', 'samuel'); assert.equal(await val('select state from public.com_certs where id = $1', a.cert_id), 'cancelled');
  await db.as('acc').ok('certificate.sent', { cert_id: b.cert_id, applied_on: day(0), reference: 'A1', expected_on: day(9) });
  await db.decideAll((await db.as('acc').ok('certificate.record', { cert_id: b.cert_id, certificate_no: 'F1', certified_on: day(0), certified_total: 11500000, retention: 500000, mandate_id: m.mandate_id, document_id: await pb('Certificate') })).request_id, 'samuel');
  await db.as('acc').ok('certificate.invoice', { cert_id: b.cert_id, invoice_no: 'LX-1', invoiced_on: day(0), due_on: day(20), due_basis: 'Clause 14', document_id: await pb('Invoice') });
  const pay = async (cert_id, amount, bank_ref) => db.decideAll((await db.as('acc').ok('receipt.record', { contract_id: id, amount, received_on: day(0), bank_ref, payer: 'Airport Group', document_id: await pb('Bank'), shares: [{ cert_id, amount }] })).request_id, 'samuel');
  await pay(b.cert_id, 11000000, 'B-1');
  const fin = async () => ({ contract_id: id, note: 'Agrees with the certificate', suppliers: 'All paid', document_id: await pb('Final account', 'FILE.A19') });
  await refused('acc', 'account.prepare', await fin(), 'policy_hold', /release plan/);
  const s = await db.as('acc').ok('security.save', { contract_id: id, kind: 'retention', title: 'Retention', amount: 500000, condition: 'After one year', due_on: day(300), owner_id: P.acc }); await db.decideAll(s.request_id, 'samuel');
  const f1 = await db.as('acc').ok('account.prepare', await fin()); assert.ok((await val('select app.com_blockers($1)', B.id)).some((x) => /final account/.test(x))); await db.decideAll(f1.request_id, 'burook', 'samuel');
  assert.deepEqual(await val('select app.com_blockers($1)', B.id), []); // the project may close; the retention keeps its owner
  await refused('pm2', 'contract.close', { contract_id: id, note: 'Done' }, 'policy_hold', /still run/);
  const r = await db.as('acc').ok('certificate.prepare', { contract_id: id, kind: 'retention', period: 'Release', basis: 'One year over', applied_total: 500000, document_id: await pb('Release request') }); await db.decideAll(r.request_id, 'pm2', 'samuel');
  await db.as('acc').ok('certificate.sent', { cert_id: r.cert_id, applied_on: day(0), reference: 'A2', expected_on: day(9) }); await db.decideAll((await db.as('acc').ok('certificate.record', { cert_id: r.cert_id, certificate_no: 'R1', certified_on: day(0), certified_total: 500000, mandate_id: m.mandate_id, document_id: await pb('Release') })).request_id, 'samuel');
  await refused('acc', 'security.close', { security_id: s.security_id, result: 'released', note: 'Paid', document_id: await pb('Proof') }, 'policy_hold'); await pay(r.cert_id, 500000, 'B-2');
  await db.decideAll((await db.as('acc').ok('security.close', { security_id: s.security_id, result: 'released', note: 'Paid', document_id: await pb('Proof') })).request_id, 'samuel');
  await db.as('pm2').ok('contract.close', { contract_id: id, note: 'Everything settled' }); await refused('acc', 'receipt.record', { contract_id: id, amount: 1, received_on: day(0), bank_ref: 'B-3', payer: 'x', document_id: await pb('x') }, 'invalid_transition', /closed/);
});
