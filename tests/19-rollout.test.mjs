// Volume 16: preparing a release, moving records in, tests, training, trial, recovery, the decision of both managers,
// start, stop and close. Every rule is tried from the wrong side first.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createDb } from './helpers/db.mjs';
import * as f from './helpers/flows.mjs';

let db, P, R;
const S = {};
const day = f.dayIn, at = f.inDays;
const val = (sql, ...a) => db.val(sql, a);
const count = (table, where = 'true', ...a) => val(`select count(*)::int from public.${table} where ${where}`, ...a);

before(async () => {
  db = await createDb();
  await f.cast(db);
  const add = (key, name, division, ...roles) => db.addPerson(key, name, { division, roles: roles.map((role) => ({ role })) });
  await add('it', 'Natan Girma', 'AIT', 'IT'); await add('acc', 'Bethel Assefa', 'AIT', 'ACC'); await add('keep', 'Yonas Desta', 'EMH', 'STORE'); await add('proc', 'Biruk Lemma', 'AIT', 'PROC'); await add('stranger', 'Ruth Haile', 'FIN');
  P = Object.fromEntries(Object.entries(db.people).map(([k, v]) => [k, v.id]));
});
after(async () => { await db?.close(); });

async function refused(who, op, payload, code, re) {
  const r = await db.as(who).cmd(op, payload);
  assert.equal(r.ok, false, `${op} should be refused for ${who}`);
  if (code) assert.equal(r.code, code, `${op}: ${r.code} ${r.message}`);
  if (re) assert.match(r.message, re);
  return r;
}
const ok = (who, op, payload = {}) => db.as(who).ok(op, { release_id: R, ...payload });
const no = (who, op, payload, code, re) => refused(who, op, { release_id: R, ...payload }, code, re);
const item = (code) => db.one('select * from public.ro_items where release_id = $1 and code = $2', [R, code]);
const release = () => db.one('select * from public.ro_releases where id = $1', [R]);
const page = (who = 'burook') => db.as(who).rpc('get_release', [R]);
const tick = async () => { const r = (await db.service().q('select public.worker_tick() as r'))[0].r; assert.equal(r.rollout.error, undefined, JSON.stringify(r.rollout)); return r; };
const next = async (who) => (await db.as(who).rpc('my_work')).next.filter((x) => x.kind === 'rollout');
/** Evidence by one person, checked by another. */
async function prove(code, by = 'it', checker = 'pm', o = {}) {
  await ok(by, 'rollout.done', { item_id: (await item(code)).id, evidence: `Evidence for ${code}`, checker_id: P[checker], ...o });
  await ok(checker, 'rollout.check', { item_id: (await item(code)).id, accept: true });
}
async function pass(code, tester = 'emp', reviewer = 'eng', o = {}) {
  const r = await ok(tester, 'rollout.attempt', { item_id: (await item(code)).id, role_used: 'Employee', start_values: 'Fresh test records', action: 'Followed the steps', actual: 'As expected', outcome: 'pass', evidence: 'Screen copies in the test folder', reviewer_id: P[reviewer], ...o });
  await ok(reviewer, 'rollout.review', { run_id: r.run_id, accept: true }); return r.run_id;
}
const source = { content: 'opening', source_system: 'Luxurycon staff list', location: 'Archive disk, folder 1, read only', extracted_at: at(-1), cutoff_at: at(-1.1) };
async function load(code, target, rows, o = {}) {
  return (await ok('it', 'rollout.import', { item_id: (await item(code)).id, target, ...source, custodian_id: P.acc, key_column: 'No', expected_rows: rows.length, owner_id: P.acc, reviewer_id: P.rev, rows, ...o })).load_id;
}
const lines = (id) => db.q('select * from public.ro_rows where load_id = $1 order by line_no', [id]);
const sign = { accept: true, parents: true, access: true, left_out: true, note: 'Compared with the source' };

test('a release has two different people in charge, and an outsider sees nothing of it', async () => {
  const base = { title: 'First office release', scope: 'Requests and approvals of the main office', build: 'build 41', coordinator_id: P.pm, backup_id: P.eng };
  await refused('emp', 'rollout.save', base, 'forbidden'); await refused('it', 'rollout.save', { ...base, backup_id: P.pm }, 'invalid_input');
  const r = await db.as('it').ok('rollout.save', base); R = r.release_id; assert.match(r.ref, /^LC-REL-/);
  assert.equal(await count('ro_items', 'release_id = $1', R), await count('ro_catalogue')); assert.equal(await count('ro_catalogue', `kind = 'test'`), 24); assert.equal(await count('ro_catalogue', `kind = 'exercise'`), 12); assert.equal(await count('ro_catalogue', `kind = 'gate'`), 13); assert.equal(await count('ro_catalogue', `kind = 'batch'`), 10);
  assert.equal(await page('stranger'), null); await no('stranger', 'rollout.process', { name: 'x', old_source: 'y' }, 'not_found');
  assert.ok(app(await page('pm')).lead); assert.ok((await next('pm')).some((x) => /Prepare the release/.test(x.action)));
  await assert.rejects(db.as('burook').q('select * from public.ro_releases'), /permission denied/);
});
const app = (v) => v.can;

test('the scope: left-out work needs the other manager, and every change starts a new revision', async () => {
  const p = { name: 'Purchase requests', old_source: 'Paper request book', new_source: 'Purchase requests in the platform', owner_id: P.acc, backup_id: P.proc };
  await no('pm', 'rollout.process', { ...p, backup_id: P.acc }, 'invalid_input'); await ok('pm', 'rollout.process', p); await no('pm', 'rollout.process', p, 'duplicate');
  await ok('pm', 'rollout.process', { name: 'Leave requests', old_source: 'Paper form', new_source: 'Requests', owner_id: P.keep, backup_id: P.rev }); assert.equal((await release()).revision, 3);
  const x = await ok('burook', 'rollout.process', { name: 'Payments', included: false, old_source: 'Peachtree', reason: 'Finance starts later' });
  await no('burook', 'rollout.agree', { process_id: x.process_id }, 'forbidden', /other manager/); await no('pm', 'rollout.agree', { process_id: x.process_id }, 'forbidden');
  assert.match((await page()).blocks.G01.join(' '), /Payments is left out without/); await ok('samuel', 'rollout.agree', { process_id: x.process_id }); assert.doesNotMatch((await page()).blocks.G01.join(' '), /Payments/);
  // a release control can never be skipped
  await no('pm', 'rollout.leave_out', { item_id: (await item('G11')).id, reason: 'No time', route: 'None' }, 'policy_hold'); await no('pm', 'rollout.leave_out', { item_id: (await item('CT02')).id, reason: 'No time', route: 'None' }, 'policy_hold');
});

test('a missing owner raises an exception and the due date stays', async () => {
  const due = at(-1); await ok('pm', 'rollout.assign', { codes: ['G05'], owner_id: P.stranger, due_at: due }); await db.q(`update public.people set status = 'suspended' where id = $1`, [P.stranger]);
  await tick(); assert.equal(await count('exceptions', `dedupe_key = $1 and state = 'open'`, `rollout-owner:${R}`), 1); assert.equal(new Date((await item('G05')).due_at).toISOString(), due);
  await db.q(`update public.people set status = 'active' where id = $1`, [P.stranger]); await tick(); assert.equal(await count('exceptions', `dedupe_key = $1 and state = 'open'`, `rollout-owner:${R}`), 0);
  assert.equal(await count('inbox_items', `recipient_id = $1 and title = 'A release check is late'`, P.stranger), 1); await tick(); assert.equal(await count('inbox_items', `recipient_id = $1 and title = 'A release check is late'`, P.stranger), 1, 'one reminder a day');
});

test('an import counts every row once, keeps the original and never guesses who a name is', async () => {
  const rows = [{ No: '1', Name: 'Hanna Bekele', Division: 'Hydraulics', Amount: '1,200' }, { No: '2', Name: 'Dawit Lakew', Division: 'EMH', Amount: '800' }, { No: '3', Name: '', Division: 'EMH', Amount: '10' }, { No: '4', Name: 'Ruth Haile', Division: 'EMH', Amount: '90' }];
  await assert.rejects(load('MB01', 'people', rows, { expected_rows: 5 }), /4 rows but 5/); await assert.rejects(load('MB01', 'people', rows, { key_column: 'Row' }), /number of each record/); await assert.rejects(load('MB01', 'items', rows), /do not belong/); await assert.rejects(load('MB01', 'people', rows, { reviewer_id: P.acc }), /other than the owner/);
  const id = S.people = await load('MB01', 'people', rows, { totals: [{ label: 'Total', column: 'Amount', expected: '2,000' }] });
  await refused('rev', 'rollout.map', { load_id: id, mapping: { full_name: 'Name' } }, 'forbidden'); await refused('it', 'rollout.map', { load_id: id, mapping: {} }, 'missing_fields'); await refused('stranger', 'rollout.map', { load_id: id, mapping: { full_name: 'Name' } }, 'not_found');
  await db.as('it').ok('rollout.map', { load_id: id, mapping: { full_name: 'Name', primary_division_id: 'Division' } });
  let r = await lines(id); assert.deepEqual(r.map((x) => x.state), ['held', 'ready', 'held', 'held']); assert.match(r[0].problem, /which division "Hydraulics"/); assert.match(r[2].problem, /Full name is missing/); assert.match(r[3].problem, /already here/);
  // the name is confirmed by a second person
  const a = await db.as('it').ok('rollout.alias', { load_id: id, kind: 'division', value: 'Hydraulics', division_id: await val(`select id from public.divisions where code = 'EMH'`) });
  await refused('it', 'rollout.alias_decide', { load_id: id, alias_id: a.alias_id, accept: true }, 'forbidden'); assert.ok((await next('acc')).some((x) => /what a name means/.test(x.action))); await db.as('acc').ok('rollout.alias_decide', { load_id: id, alias_id: a.alias_id, accept: true });
  assert.equal((await lines(id))[0].state, 'ready');
  await refused('it', 'rollout.row', { load_id: id, row_id: r[3].id, choice: 'match', ref: 'NOPE', reason: 'Same person' }, 'invalid_input');
  await db.as('it').ok('rollout.row', { load_id: id, row_id: r[3].id, choice: 'match', ref: await val('select employee_ref from public.people where id = $1', P.stranger), reason: 'Same phone number' });
  await db.as('it').ok('rollout.row', { load_id: id, row_id: r[2].id, choice: 'omit', reason: 'Empty line in the list' });
  await assert.rejects(db.q(`update public.ro_rows set raw = '{}' where id = $1`, [r[0].id]), /extract cannot be changed/); await assert.rejects(db.q('delete from public.ro_rows where id = $1', [r[0].id]), /extract cannot be changed/);
  const v = await db.as('rev').rpc('get_import', [id]); assert.equal(v.totals[0].actual, 2100); assert.match(v.blocks.join(' '), /control total/); assert.equal(v.can.work, false); assert.equal(v.can.sign, true);
  await refused('rev', 'rollout.sign', { load_id: id, ...sign }, 'policy_hold', /control total/); await db.as('it').ok('rollout.stop_import', { load_id: id, reason: 'The source total was wrong' });
});

test('a rehearsal leaves nothing behind, the load runs once, and the same file again adds nobody', async () => {
  const rows = [{ No: '1', Name: 'Hanna Bekele' }, { No: '2', Name: 'Dawit Lakew' }]; const before = await count('people');
  const id = S.staff = await load('MB01', 'people', rows); await db.as('it').ok('rollout.map', { load_id: id, mapping: { full_name: 'Name' } });
  await refused('it', 'rollout.rehearse', { load_id: id }, 'forbidden', /Only management/); await refused('rev', 'rollout.rehearse', { load_id: id }, 'forbidden');
  const one = await db.as('burook').ok('rollout.rehearse', { load_id: id }); assert.equal(one.made, 2); assert.equal(await count('people'), before); assert.equal(await count('ro_keys'), 0); assert.ok((await lines(id)).every((x) => x.state === 'ready'));
  await refused('rev', 'rollout.sign', { load_id: id, ...sign }, 'policy_hold', /1 of 2/); await db.as('burook').ok('rollout.rehearse', { load_id: id });
  await refused('burook', 'rollout.load', { load_id: id, restore_point: 'x' }, 'invalid_transition'); await refused('it', 'rollout.sign', { load_id: id, ...sign }, 'forbidden'); await refused('rev', 'rollout.sign', { load_id: id, ...sign, access: false }, 'missing_fields');
  assert.ok((await next('rev')).some((x) => x.id === id)); await db.as('rev').ok('rollout.sign', { load_id: id, ...sign });
  await refused('rev', 'rollout.load', { load_id: id, restore_point: 'x' }, 'forbidden'); await db.as('burook').ok('rollout.load', { load_id: id, restore_point: 'Backup 41' }); assert.equal(await count('people'), before + 2); await refused('burook', 'rollout.load', { load_id: id, restore_point: 'x' }, 'invalid_transition');
  assert.equal(await count('people', `full_name = 'Hanna Bekele' and status = 'pending'`), 1, 'a person who was moved in cannot sign in yet');
  // the same file, then one changed line
  const again = await load('MB01', 'people', rows); await db.as('it').ok('rollout.map', { load_id: again, mapping: { full_name: 'Name' } }); assert.deepEqual((await lines(again)).map((x) => x.state), ['same', 'same']); await db.as('it').ok('rollout.stop_import', { load_id: again, reason: 'Nothing new' });
  await db.q(`update public.people set phone = '0911' where full_name = 'Hanna Bekele'`);
  const change = await load('MB01', 'people', [{ No: '1', Name: 'Hanna Bekele Tola' }, rows[1]], { content: 'changes' }); await db.as('it').ok('rollout.map', { load_id: change, mapping: { full_name: 'Name' } });
  const r = await lines(change); assert.deepEqual(r.map((x) => x.state), ['held', 'same']); assert.match(r[0].problem, /Name was Hanna Bekele, now Hanna Bekele Tola/);
  await db.as('it').ok('rollout.row', { load_id: change, row_id: r[0].id, choice: 'keep', reason: 'The record here is right' }); for (const _ of [1, 2]) await db.as('burook').ok('rollout.rehearse', { load_id: change });
  await db.as('rev').ok('rollout.sign', { load_id: change, ...sign }); await db.as('burook').ok('rollout.load', { load_id: change, restore_point: 'Backup 42' });
  assert.equal(await count('people'), before + 2); assert.equal(await val(`select phone from public.people where full_name = 'Hanna Bekele'`), '0911', 'the later edit stays'); assert.equal(await val(`select revision from public.ro_keys where record_key = '1'`), 2);
});

test('two suppliers with one name wait for Finance, and a refused row takes the whole load back', async () => {
  const rows = [{ No: 'S1', Name: 'Nile Pumps', Kind: 'trader', Reg: '100' }, { No: 'S2', Name: 'Nile  pumps', Kind: 'trader', Reg: '200' }, { No: 'S3', Name: 'Abay Steel', Kind: 'manufacturer', Reg: '300' }];
  const id = await load('MB06', 'suppliers', rows, { source_system: 'Peachtree vendors' }); await db.as('it').ok('rollout.map', { load_id: id, mapping: { legal_name: 'Name', kind: 'Kind', registration: 'Reg' } });
  const r = await lines(id); assert.deepEqual(r.map((x) => x.state), ['held', 'held', 'ready']); assert.match(r[0].problem, /Finance decides/); const say = { load_id: id, choice: 'different', reason: 'Two registrations' };
  await refused('it', 'rollout.row', { ...say, row_id: r[0].id }, 'forbidden'); await db.as('acc').ok('rollout.row', { ...say, row_id: r[0].id }); await db.as('acc').ok('rollout.row', { ...say, row_id: r[1].id }); assert.ok((await lines(id)).every((x) => x.state === 'ready'));
  for (const _ of [1, 2]) assert.equal((await db.as('acc').ok('rollout.rehearse', { load_id: id })).made, 3); await db.as('rev').ok('rollout.sign', { load_id: id, ...sign });
  // somebody registers one of them by hand in the meantime
  await db.as('acc').ok('supplier.save', { legal_name: 'Abay Steel', kind: 'manufacturer' }); const n = await count('buy_suppliers'); const x = await db.as('acc').ok('rollout.load', { load_id: id, restore_point: 'Backup 43' });
  assert.match(x.warning, /Nothing was loaded/); assert.equal(x.not_done, true); assert.equal(await count('buy_suppliers'), n); const h = (await lines(id))[2]; assert.equal(h.state, 'held'); assert.equal(await val('select state from public.ro_loads where id = $1', id), 'staging');
  await db.as('acc').ok('rollout.row', { load_id: id, row_id: h.id, choice: 'match', ref: await val(`select ref from public.buy_suppliers where legal_name = 'Abay Steel'`), reason: 'Registered by hand' });
  for (const _ of [1, 2]) await db.as('acc').ok('rollout.rehearse', { load_id: id }); await db.as('rev').ok('rollout.sign', { load_id: id, ...sign }); await db.as('acc').ok('rollout.load', { load_id: id, restore_point: 'Backup 43' });
  assert.equal(await count('buy_suppliers', `legal_name ilike '%(registration %'`), 2); const c = (await db.as('acc').rpc('get_import', [id])).counts; assert.ok((await db.as('acc').rpc('get_import', [id])).rows.every((x) => x.open)); assert.ok((await db.as('it').rpc('get_import', [id])).rows.every((x) => !x.open), 'IT may not open suppliers'); assert.equal(c.rows, c.loaded + c.same + c.omitted);
});

test('projects arrive as drafts, renewals unverified, and items provisional', async () => {
  const p = await load('MB02', 'projects', [{ No: 'P1', Name: 'Old Palace garden', Route: 'direct' }], { source_system: 'Project list' }); await db.as('it').ok('rollout.map', { load_id: p, mapping: { name: 'Name', entry_route: 'Route' } });
  const l = await load('MB09', 'renewals', [{ No: 'L1', Kind: 'license', Title: 'Import licence', Office: 'Trade bureau', By: 'Biruk', Check: 'Selam', Days: '30', Until: '31/03/2027' }], { source_system: 'Licence folder' });
  await db.as('it').ok('rollout.map', { load_id: l, mapping: { kind: 'Kind', title: 'Title', issuing_office: 'Office', processor_id: 'By', verifier_id: 'Check', lead_days: 'Days', expiry_date: 'Until' } }); assert.match((await lines(l))[0].problem, /who "Biruk" is/);
  await db.as('it').ok('rollout.row', { load_id: l, row_id: (await lines(l))[0].id, choice: 'correct', values: { processor_id: await val('select employee_ref from public.people where id = $1', P.proc), verifier_id: await val('select employee_ref from public.people where id = $1', P.rev) }, reason: 'Named by the owner' });
  const i = await load('MB07', 'items', [{ No: 'I1', Name: 'PVC elbow 50', Cat: 'component', Track: 'quantity', Unit: 'piece' }], { source_system: 'Stock cards' }); await db.as('it').ok('rollout.map', { load_id: i, mapping: { name: 'Name', category: 'Cat', tracking: 'Track', unit: 'Unit' } });
  for (const [id, who] of [[p, 'burook'], [l, 'burook'], [i, 'keep']]) { if (who === 'keep') await db.q('update public.ro_loads set custodian_id = $1 where id = $2', [P.keep, id]); for (const _ of [1, 2]) assert.equal((await db.as(who).ok('rollout.rehearse', { load_id: id })).failed, 0); await db.as('rev').ok('rollout.sign', { load_id: id, ...sign }); await db.as(who).ok('rollout.load', { load_id: id, restore_point: 'Backup 44' }); }
  for (const id of [p, l, i]) assert.equal((await db.as('burook').rpc('get_import', [id])).rows[0].open, true, 'the loader can open what was loaded');
  assert.equal(await val(`select stage from public.projects where name = 'Old Palace garden'`), 'draft'); assert.equal(await val(`select state from public.stock_items where name = 'PVC elbow 50'`), 'provisional'); assert.notEqual(await val(`select state from public.renewals where title = 'Import licence'`), 'active');
  assert.equal(await count('renewal_revisions', `state = 'verified' and renewal_id = (select id from public.renewals where title = 'Import licence')`), 0);
  // records of other kinds are entered on their own page and linked by number
  const k = await load('MB03', 'linked', [{ No: 'D1', Here: 'LC-NOTHING' }], { source_system: 'File room' }); await db.as('it').ok('rollout.map', { load_id: k, mapping: { platform_ref: 'Here' } }); assert.match((await lines(k))[0].problem, /no record/);
  await refused('burook', 'rollout.done', { release_id: R, item_id: (await item('MB03')).id, evidence: 'x', checker_id: P.rev }, 'policy_hold', /not finished/); await db.as('it').ok('rollout.stop_import', { load_id: k, reason: 'Linked later' });
});

test('a test keeps every attempt, needs another reviewer, and a crash is no proof of a refusal', async () => {
  const i = await item('TA04'); const t = { item_id: i.id, role_used: 'Manager', start_values: 'No change open', action: 'Confirmed once', actual: 'Refused', evidence: 'Screen copy', reviewer_id: P.eng };
  await no('emp', 'rollout.attempt', { ...t, outcome: 'fail' }, 'not_found'); await ok('pm', 'rollout.trainee', { person_id: P.emp, part: 'employee' });
  await no('emp', 'rollout.attempt', { ...t, outcome: 'pass', reviewer_id: P.emp }, 'forbidden'); await no('emp', 'rollout.attempt', { ...t, outcome: 'pass', refused: true }, 'missing_fields', /reason the system gave/);
  const one = await ok('emp', 'rollout.attempt', { ...t, outcome: 'fail', actual: 'The new route was active' }); await no('emp', 'rollout.review', { run_id: one.run_id, accept: true }, 'forbidden'); await ok('eng', 'rollout.review', { run_id: one.run_id, accept: true }); assert.match((await page()).blocks.G06.join(' '), /One confirmation for a change of duties failed/);
  const d = await ok('emp', 'rollout.defect', { run_id: one.run_id, severity: 'S2', title: 'One confirmation is enough', affected: 'Management duties', role_used: 'Manager', expected: 'Old route stays', actual: 'New route active', impact: 'Wrong approver', owner_id: P.it, next_review_at: at(1) }); S.defect = d.defect_id;
  const two = await ok('emp', 'rollout.attempt', { ...t, outcome: 'pass', refused: true, refusal: 'The other manager must confirm', no_trace: true }); assert.equal(two.attempt, 2); await ok('eng', 'rollout.review', { run_id: two.run_id, accept: true });
  assert.equal(await count('ro_runs', 'item_id = $1', i.id), 2); await assert.rejects(db.q(`update public.ro_runs set outcome = 'pass' where id = $1`, [one.run_id]), /cannot be changed/); S.run = two.run_id;
  // the trainee sees the state and their own report, not the names of others or the log
  const mine = await page('emp'); assert.equal(mine.team, false); assert.equal(mine.defects.length, 1); assert.equal(mine.loads.length, 0); assert.equal(mine.history.length, 0); assert.ok(mine.trainees.every((x) => x.mine));
});

test('a major problem cannot be accepted, and its repair is tested by somebody else', async () => {
  const d = { defect_id: S.defect }; const fix = { ...d, fix_build: 'build 42', fix_note: 'Both confirmations are counted', recovered: 'No record was affected' };
  await refused('burook', 'rollout.accept_risk', { ...d, workaround: 'Careful', until: day(5) }, 'policy_hold'); await refused('it', 'rollout.regrade', { ...d, severity: 'S4', reason: 'Small', owner_id: P.it, next_review_at: at(1) }, 'forbidden');
  await refused('it', 'rollout.fix', { ...fix, verifier_id: P.it }, 'forbidden'); await db.as('it').ok('rollout.fix', { ...fix, verifier_id: P.eng }); await refused('it', 'rollout.retest', { ...d, accept: true, note: 'ok' }, 'forbidden');
  await refused('eng', 'rollout.retest', { ...d, accept: true, note: 'Runs' }, 'missing_fields', /without permission/); const all = { ...d, accept: true, note: 'All three ran', original: true, neighbour: true, denied: true }; await refused('eng', 'rollout.retest', all, 'policy_hold', /build 42/);
  const r = await release(); const keep = { title: r.title, scope: r.scope, coordinator_id: r.coordinator_id, backup_id: r.backup_id, restrictions: 'None', stop_conditions: 'A wrong approval or a lost record' }; await no('pm', 'rollout.save', { ...keep, build: 'build 42' }, 'missing_fields'); await ok('pm', 'rollout.save', { ...keep, build: 'build 42', reason: 'Repair of the confirmation' });
  await db.as('eng').ok('rollout.retest', all); assert.equal(await val('select state from public.ro_defects where id = $1', S.defect), 'closed');
  // the new build makes the passed test old until somebody says why it still holds
  assert.equal((await page()).items.find((x) => x.code === 'TA04').state, 'old'); await no('emp', 'rollout.carry', { run_id: S.run, reason: 'x', reviewer_id: P.emp }, 'forbidden');
  const c = await ok('emp', 'rollout.carry', { run_id: S.run, reason: 'The repair is the one this attempt ran on', reviewer_id: P.eng }); await ok('eng', 'rollout.review', { run_id: c.run_id, accept: true }); assert.equal((await page()).items.find((x) => x.code === 'TA04').state, 'passed');
  // a small problem can be accepted for a time by management
  const s = await ok('emp', 'rollout.defect', { severity: 'S3', title: 'Slow list', affected: 'Requests', role_used: 'Employee', expected: 'Quick', actual: 'Four seconds', impact: 'Waiting', owner_id: P.it, next_review_at: at(1) }); S.small = s.defect_id;
  await refused('pm', 'rollout.accept_risk', { defect_id: s.defect_id, workaround: 'Use the filter', until: day(9) }, 'forbidden'); await db.as('burook').ok('rollout.accept_risk', { defect_id: s.defect_id, workaround: 'Use the filter', until: day(9) });
  await db.q('update public.ro_defects set accepted_until = $1 where id = $2', [day(-1), s.defect_id]); await tick(); assert.equal(await val('select state from public.ro_defects where id = $1', s.defect_id), 'open'); await db.as('burook').ok('rollout.accept_risk', { defect_id: s.defect_id, workaround: 'Use the filter', until: day(9) });
});

test('training counts only with a second example done alone, seen by another person', async () => {
  await ok('pm', 'rollout.trainee', { person_id: P.keep, part: 'employee', is_backup: true }); await ok('pm', 'rollout.trainee', { person_id: P.rev, part: 'employee' }); for (const k of ['acc', 'proc']) await ok('pm', 'rollout.trainee', { person_id: P[k], part: k === 'acc' ? 'accountant' : 'processor' });
  const list = await db.q('select e.id, p.id person from public.ro_trainees e join public.people p on p.id = e.person_id where e.release_id = $1', [R]); const of = (k) => list.find((x) => x.person === P[k]).id; const t = { held_on: day(0), exercise: 'File a request and follow it' };
  await no('emp', 'rollout.train', { trainee_id: of('emp'), ...t, unaided: true, passed: true }, 'forbidden'); await no('pm', 'rollout.train', { trainee_id: of('emp'), ...t, passed: true }, 'policy_hold', /Attendance/); await no('pm', 'rollout.train', { trainee_id: of('emp'), ...t, passed: false }, 'missing_fields');
  await ok('pm', 'rollout.train', { trainee_id: of('emp'), ...t, passed: false, gaps: 'Did not find the draft', retrain_on: day(2) }); assert.match((await page()).blocks.G09.join(' '), /has not passed/); assert.deepEqual((await page('acc')).blocks.G09, ['The training is not complete.']);
  for (const k of ['emp', 'keep', 'rev', 'acc', 'proc']) await ok('pm', 'rollout.train', { trainee_id: of(k), ...t, unaided: true, passed: true }); assert.match((await page()).blocks.G09.join(' '), /the accountant has no backup/);
  for (const [k, part] of [['proc', 'accountant'], ['acc', 'processor']]) { const x = await ok('pm', 'rollout.trainee', { person_id: P[k], part, is_backup: true }); await ok('pm', 'rollout.train', { trainee_id: x.trainee_id, ...t, unaided: true, passed: true }); }
  assert.deepEqual((await page()).blocks.G09, ['No evidence is recorded for this control.']);
});

test('the trial needs five working days in a row, a day off and every difference explained', async () => {
  const days = []; let off = null; for (let n = 1; days.length < 5 || !off; n++) { if (await val('select app.is_working_day($1::date)', day(-n))) { if (days.length < 5) days.push(day(-n)); } else off ??= day(-n); }
  await no('emp', 'rollout.day', { on_date: days[0], compared: 'x' }, 'forbidden'); await no('pm', 'rollout.day', { on_date: days[0], compared: '12 cases', difference: 'One amount' }, 'missing_fields');
  for (const [i, d] of days.entries()) await ok('pm', 'rollout.day', { on_date: d, compared: '12 cases, 3 amounts, 2 deadlines', ...(i === 2 ? { difference: 'One amount differs', source: 'Receipt 88', owner_id: P.acc } : {}), shows: [['without_ai'], ['phone'], ['handover'], [], []][i] });
  let b = (await page()).blocks.G10.join(' '); assert.match(b, /2 of 5/); assert.match(b, /No nonworking day/); assert.match(b, /without an explanation: 1/); assert.match(b, /handover/); await no('pm', 'rollout.day', { on_date: days[0], compared: 'again' }, 'duplicate');
  const x = await val('select id from public.ro_days where release_id = $1 and on_date = $2', R, days[2]); await no('proc', 'rollout.explain', { day_id: x, resolution: 'x' }, 'forbidden'); await ok('acc', 'rollout.explain', { day_id: x, resolution: 'Receipt entered twice on paper' });
  await ok('pm', 'rollout.day', { on_date: off, compared: 'No case, one reminder' }); assert.deepEqual((await page()).blocks.G10, ['No evidence is recorded for this control.']);
});

test('recovery: the lost time and the downtime are worked out, and a business owner confirms', async () => {
  const at0 = Date.parse(at(-3)); const iso = (m) => new Date(at0 + m * 60000).toISOString(); const c = { incident_at: iso(12), point_at: iso(0), restored_at: iso(222), fallback_minutes: 75, manifest: 'Database, files, keys', external: 'Bank list compared', confirmer_id: P.acc };
  await no('acc', 'rollout.recovery', c, 'forbidden'); await no('it', 'rollout.recovery', { ...c, point_at: iso(20) }, 'invalid_input'); await no('it', 'rollout.recovery', { ...c, confirmer_id: P.it }, 'forbidden');
  const bad = await ok('it', 'rollout.recovery', { ...c, unresolved: 'One agreement is missing' }); await no('acc', 'rollout.confirm', { recovery_id: bad.recovery_id, accept: true, note: 'ok' }, 'policy_hold'); await ok('acc', 'rollout.confirm', { recovery_id: bad.recovery_id, accept: false, note: 'Find the agreement' });
  const r = await ok('it', 'rollout.recovery', c); await no('it', 'rollout.confirm', { recovery_id: r.recovery_id, accept: true, note: 'ok' }, 'forbidden'); await ok('acc', 'rollout.confirm', { recovery_id: r.recovery_id, accept: true, note: 'Ten records opened' });
  const v = (await page()).recoveries.find((x) => x.id === r.recovery_id); assert.deepEqual([v.lost, v.down], [12, 210]); assert.deepEqual((await page()).blocks.G11, ['No evidence is recorded for this control.']);
});

test('the latest safe time is the resume time less the measured return and the margin', async () => {
  const day0 = Date.parse(at(1)); const h = (x) => new Date(day0 + x * 3600000).toISOString(); S.plan = { starts_at: h(2.5), meeting_at: h(2.25), resume_by: h(4), margin_minutes: 15, support_id: P.it, support_backup_id: P.eng, stopper_id: P.keep, continuity_id: P.proc, monitoring: 'IT looks at the health page twice a day', next_review_at: at(3) };
  await no('acc', 'rollout.plan', S.plan, 'forbidden'); await no('pm', 'rollout.plan', { ...S.plan, meeting_at: h(3.5) }, 'invalid_input'); await no('pm', 'rollout.plan', { ...S.plan, support_backup_id: P.it }, 'invalid_input');
  await no('pm', 'rollout.plan', { ...S.plan, starts_at: h(2.75) }, 'invalid_input', /cannot run again in time/);
  const r = await ok('pm', 'rollout.plan', S.plan); assert.equal(new Date(await val('select app.ro_deadline(r) from public.ro_releases r where id = $1', R)).toISOString(), h(2.5), '17:00 less 75 and 15 minutes is 15:30');
  assert.equal(new Date(r.latest_safe).toISOString(), h(2.25), 'the earlier of the deadline and the meeting'); assert.equal(new Date((await item('CT04')).due_at).toISOString(), h(0.5));
  // without a measured return nobody knows the latest moment
  const c = await val(`select id from public.ro_recoveries where release_id = $1 and state = 'confirmed'`, R); await db.q(`update public.ro_recoveries set state = 'open' where id = $1`, [c]); assert.equal((await page()).release.latest_safe, null); await db.q(`update public.ro_recoveries set state = 'confirmed' where id = $1`, [c]);
  // a meeting that began in time may finish after its planned moment
  await db.q(`update public.ro_releases set meeting_at = now() - interval '1 minute' where id = $1`, [R]); assert.match((await page()).blocks.G12.join(' '), /has passed/); await db.q(`update public.ro_releases set meeting_at = $1 where id = $2`, [S.plan.meeting_at, R]);
});

test('go is refused while one point is open, and every skipped step is named', async () => {
  await no('emp', 'rollout.meeting', {}, 'forbidden'); await ok('pm', 'rollout.meeting'); const d = (await page()).decisions[0]; assert.ok(d.open_points > 20); assert.ok((await next('samuel')).some((x) => /go or hold/.test(x.action)));
  await no('pm', 'rollout.vote', { decision_id: d.id, choice: 'go' }, 'forbidden'); await no('burook', 'rollout.vote', { decision_id: d.id, choice: 'go' }, 'policy_hold', /Go is not possible/); await no('burook', 'rollout.vote', { decision_id: d.id, choice: 'hold' }, 'missing_fields');
  await ok('burook', 'rollout.vote', { decision_id: d.id, choice: 'hold', note: 'Tests are missing' }); assert.equal((await release()).state, 'hold');
  await no('it', 'rollout.start', { evidence: 'x', checker_id: P.pm }, 'invalid_transition');
});

test('with every point proven both managers say go, and only then can it start', async () => {
  // the rest of the scope: left out by the coordinator, agreed by a manager
  for (const code of ['MB02', 'MB03', 'MB04', 'MB05', 'MB07', 'MB08', 'MB10', 'BA03', 'D01', 'D02', 'D03', 'D04', 'D05', 'D06', 'D07']) { await ok('pm', 'rollout.leave_out', { item_id: (await item(code)).id, reason: 'Not part of the first release', route: 'The present way of working' }); await ok('samuel', 'rollout.agree', { item_id: (await item(code)).id }); }
  for (const i of await db.q(`select i.code from public.ro_items i join public.ro_catalogue k on k.code = i.code where i.release_id = $1 and i.included and k.kind in ('test', 'exercise') order by 1`, [R])) await pass(i.code);
  await no('it', 'rollout.done', { item_id: (await item('MB01')).id, evidence: 'x', checker_id: P.pm }, 'forbidden'); await ok('pm', 'rollout.assign', { owner_id: P.it, codes: (await db.q(`select code from public.ro_catalogue where kind in ('batch', 'gate', 'cutover', 'follow')`)).map((x) => x.code) });
  for (const c of ['MB01', 'MB06', 'MB09']) await prove(c); await no('it', 'rollout.done', { item_id: (await item('CT03')).id, evidence: 'x', checker_id: P.pm }, 'policy_hold', /Freeze scope/); for (const c of ['CT01', 'CT02', 'CT03', 'CT04', 'CT05', 'CT06']) await prove(c);
  for (let g = 1; g <= 13; g++) if (g !== 12) await prove(`G${String(g).padStart(2, '0')}`); await no('it', 'rollout.done', { item_id: (await item('G12')).id, evidence: 'x', checker_id: P.it }, 'forbidden');
  await ok('it', 'rollout.done', { item_id: (await item('G12')).id, evidence: 'All steps', checker_id: P.pm }); await no('eng', 'rollout.check', { item_id: (await item('G12')).id, accept: true }, 'forbidden'); await ok('pm', 'rollout.check', { item_id: (await item('G12')).id, accept: true });
  assert.deepEqual(Object.values((await page()).blocks).flat(), []);
  // evidence that moves during the review makes it void
  await ok('pm', 'rollout.meeting'); let d = (await page()).decisions[0]; assert.equal(d.open_points, 0); await ok('emp', 'rollout.defect', { severity: 'S1', title: 'Approval of the wrong order', affected: 'Requests', role_used: 'Manager', expected: 'x', actual: 'y', impact: 'z', owner_id: P.it, next_review_at: at(1) });
  await no('burook', 'rollout.vote', { decision_id: d.id, choice: 'go' }, 'policy_hold'); const s1 = await val(`select id from public.ro_defects where title = 'Approval of the wrong order'`); await db.as('it').ok('rollout.fix', { defect_id: s1, fix_build: 'build 42', fix_note: 'It was a training record', recovered: 'None', verifier_id: P.eng }); await db.as('eng').ok('rollout.retest', { defect_id: s1, accept: true, original: true, neighbour: true, denied: true, note: 'Three paths' });
  await no('burook', 'rollout.vote', { decision_id: d.id, choice: 'go' }, 'stale_version'); assert.equal((await page()).evidence_changed, true); await ok('burook', 'rollout.vote', { decision_id: d.id, choice: 'hold', note: 'Look at the new evidence' });
  await ok('pm', 'rollout.meeting'); d = (await page()).decisions[0]; assert.equal((await ok('burook', 'rollout.vote', { decision_id: d.id, choice: 'go' })).outcome, null); await no('burook', 'rollout.vote', { decision_id: d.id, choice: 'go' }, 'duplicate'); assert.equal((await release()).state, 'deciding', 'one manager is not enough');
  assert.equal((await ok('samuel', 'rollout.vote', { decision_id: d.id, choice: 'go' })).outcome, 'go'); await no('it', 'rollout.start', { evidence: 'x', checker_id: P.pm }, 'policy_hold', /later start/); assert.equal(await count('ro_controls'), 0, 'no authority moves before the start');
  // another date brings a new decision, the last steps are done again, and the tests stay valid
  const rev = (await release()).revision; await no('pm', 'rollout.meeting', {}, 'invalid_transition', /already said go/); const later = (x) => new Date(Date.parse(x) - 60000).toISOString();
  await ok('pm', 'rollout.plan', { ...S.plan, starts_at: later(S.plan.starts_at) }); assert.equal((await release()).state, 'preparing'); assert.equal((await release()).revision, rev); assert.deepEqual([(await item('CT02')).state, (await item('CT03')).state, (await item('CT06')).state, (await item('CT07')).state], ['checked', 'open', 'open', 'open']); assert.equal((await page()).items.find((x) => x.code === 'TA04').state, 'passed');
  for (const c of ['CT03', 'CT04', 'CT05', 'CT06']) await prove(c); await ok('pm', 'rollout.meeting'); d = (await page()).decisions[0]; for (const k of ['burook', 'samuel']) await ok(k, 'rollout.vote', { decision_id: d.id, choice: 'go' }); assert.equal((await release()).state, 'go');
  // so does a changed stop condition, and evidence that moved after the go
  const r0 = await release(); await ok('pm', 'rollout.save', { title: r0.title, scope: r0.scope, build: r0.build, coordinator_id: r0.coordinator_id, backup_id: r0.backup_id, restrictions: r0.restrictions, stop_conditions: 'Any wrong approval', reason: 'Stricter' }); assert.equal((await release()).state, 'preparing');
  await ok('pm', 'rollout.meeting'); d = (await page()).decisions[0]; for (const k of ['burook', 'samuel']) await ok(k, 'rollout.vote', { decision_id: d.id, choice: 'go' });
  const s4 = await ok('emp', 'rollout.defect', { severity: 'S4', title: 'Small gap in a list', affected: 'Requests', role_used: 'Employee', expected: 'x', actual: 'y', impact: 'Looks', owner_id: P.it, next_review_at: at(1) }); await db.as('burook').ok('rollout.accept_risk', { defect_id: s4.defect_id, workaround: 'None needed', until: day(9) });
  assert.equal((await page()).evidence_changed, true); assert.equal((await page('pm')).can.meeting, true); await ok('pm', 'rollout.meeting'); d = (await page()).decisions[0]; for (const k of ['burook', 'samuel']) await ok(k, 'rollout.vote', { decision_id: d.id, choice: 'go' }); assert.equal((await page()).evidence_changed, false);
  const e = await db.as('it').rpc('release_evidence', [d.id]); assert.equal(e.votes.length, 2); assert.ok(e.evidence.checks.length > 50); assert.equal(await db.as('emp').rpc('release_evidence', [d.id]), null);
});

const sync = () => db.q(`update public.ro_decisions d set snapshot = app.ro_snapshot(r) from public.ro_releases r where r.id = d.release_id and r.id = $1 and d.outcome = 'go'`, [R]);
test('start moves authority for the named processes only', async () => {
  await db.q(`update public.ro_releases set starts_at = now() - interval '1 minute', resume_by = now() + interval '60 minutes' where id = $1`, [R]); await no('it', 'rollout.start', { evidence: 'Switched', checker_id: P.pm }, 'policy_hold', /too late/);
  await db.q(`update public.ro_releases set resume_by = now() + interval '5 hours', meeting_at = now() + interval '1 minute' where id = $1`, [R]); await no('it', 'rollout.start', { evidence: 'x', checker_id: P.pm }, 'stale_version', /new decision/); await sync(); await no('emp', 'rollout.start', { evidence: 'x', checker_id: P.pm }, 'forbidden'); await ok('it', 'rollout.start', { evidence: 'Paper book closed', checker_id: P.pm });
  const c = await db.as('emp').rpc('record_controls'); assert.deepEqual(c.map((x) => [x.process, x.kind]), [['Leave requests', 'platform'], ['Purchase requests', 'platform']]); assert.equal(await count('ro_controls', `kind = 'before'`), 2);
  assert.equal(await count('inbox_items', `title = 'Work moved to the platform' and recipient_id = $1`, P.emp), 1); await no('pm', 'rollout.save', { title: 'x', scope: 'x', build: 'x', coordinator_id: P.pm, backup_id: P.eng }, 'invalid_transition', /live/); 
  // the check of the register may come back: it is repaired and checked again
  const ct = (await item('CT08')).id; await ok('pm', 'rollout.check', { item_id: ct, accept: false, note: 'One process still shows paper' }); assert.equal((await page('it')).items.find((x) => x.code === 'CT08').can.done, true); assert.ok((await next('it')).some((x) => /Prepare the release/.test(x.action)));
  await ok('it', 'rollout.done', { item_id: ct, evidence: 'Notice replaced', checker_id: P.pm }); await ok('pm', 'rollout.check', { item_id: ct, accept: true });
  // the next working day after a start on a day off is the first working day, not the second
  const first = await val(`select app.add_working_days((select max(d)::date from generate_series(app.business_date() - 14, app.business_date(), '1 day') d where app.is_working_day(d::date)), 1)::text`); assert.equal(await val(`select (due_at at time zone 'Africa/Addis_Ababa')::date::text from public.ro_items where release_id = $1 and code = 'RV02'`, R), first);
});

test('stop is immediate, and work reopens only after every entry of the register is settled', async () => {
  const s = { scope: 'All purchase requests', consequence: 'New requests wait', register: 'Continuity register 1, main office', recovery_id: P.it }; await no('emp', 'rollout.stop', s, 'forbidden'); await ok('keep', 'rollout.stop', s);
  assert.ok((await db.as('emp').rpc('record_controls')).every((x) => x.kind === 'continuity' && /register 1/.test(x.source))); assert.ok((await next('it')).some((x) => /Recover a stopped/.test(x.action))); assert.equal(await count('exceptions', `dedupe_key = $1 and state = 'open'`, `rollout-stop:${R}`), 1);
  await no('emp', 'rollout.log', { happened_at: at(0), what: 'Order by phone', authorizer_id: P.burook }, 'forbidden'); const l = await ok('proc', 'rollout.log', { happened_at: at(0), what: 'Order by phone to Nile Pumps', authorizer_id: P.burook, external: true }); assert.equal(l.no, 1); await ok('proc', 'rollout.log', { happened_at: at(0), what: 'Leave of one day', authorizer_id: P.samuel });
  // a critical problem found in use: the repair is installed, then tested by another person
  const c1 = (await ok('it', 'rollout.defect', { severity: 'S1', title: 'Requests are lost', affected: 'Requests', role_used: 'Employee', expected: 'x', actual: 'y', impact: 'z', owner_id: P.it, next_review_at: at(1) })).defect_id; await db.as('it').ok('rollout.fix', { defect_id: c1, fix_build: 'build 43', fix_note: 'Saved twice', recovered: 'Two requests entered again', verifier_id: P.stranger });
  await db.q(`update public.people set status = 'suspended' where id = $1`, [P.stranger]); await refused('it', 'rollout.tester', { defect_id: c1, verifier_id: P.it, reason: 'Left' }, 'forbidden'); await db.as('it').ok('rollout.tester', { defect_id: c1, verifier_id: P.eng, reason: 'The tester left' }); await db.q(`update public.people set status = 'active' where id = $1`, [P.stranger]);
  const good = { defect_id: c1, accept: true, original: true, neighbour: true, denied: true, note: 'All ran' }; await refused('eng', 'rollout.retest', good, 'policy_hold', /build 43/); await refused('acc', 'rollout.install', { defect_id: c1, reason: 'x' }, 'forbidden'); await db.as('it').ok('rollout.install', { defect_id: c1, reason: 'Installed at noon' }); assert.equal((await release()).build, 'build 43'); await db.as('eng').ok('rollout.retest', good);
  const go = { checks: 'Ten records compared', uncertainty: 'None', records: true, people: true, messages: true }; await no('burook', 'rollout.reopen', go, 'policy_hold', /not settled: 2/); const log = (await page()).log; const ext = log.find((x) => x.external); await no('proc', 'rollout.settle', { log_id: ext.id, settled_ref: 'LC-PR-1', proof: 'Mail' }, 'forbidden'); await no('acc', 'rollout.settle', { log_id: ext.id, settled_ref: 'LC-PR-1' }, 'missing_fields');
  await ok('acc', 'rollout.settle', { log_id: ext.id, settled_ref: 'LC-PR-1', proof: 'Mail of the supplier' }); await ok('proc', 'rollout.settle', { log_id: log.find((x) => !x.external).id, settled_ref: 'LC-RQ-1' });
  await no('pm', 'rollout.reopen', go, 'forbidden'); await no('burook', 'rollout.reopen', { ...go, people: false }, 'missing_fields'); await ok('burook', 'rollout.reopen', go); assert.ok((await db.as('emp').rpc('record_controls')).every((x) => x.kind === 'platform'));
  assert.equal(await count('exceptions', `dedupe_key = $1 and state = 'open'`, `rollout-stop:${R}`), 0);
});

test('the reviews after the start, the choice of both managers, and closing with the work moved back', async () => {
  await no('burook', 'rollout.close', { note: 'Done' }, 'policy_hold', /review after the start/); for (const c of ['CT09', 'RV01', 'RV02', 'RV03', 'RV04']) await prove(c);
  const last = { item_id: (await item('RV05')).id, evidence: 'Too much paper left', checker_id: P.samuel }; await no('pm', 'rollout.done', { ...last, choice: 'continue' }, 'forbidden'); await no('burook', 'rollout.done', last, 'missing_fields'); await ok('burook', 'rollout.done', { ...last, choice: 'reverse' }); await ok('samuel', 'rollout.check', { item_id: last.item_id, accept: true });
  await no('burook', 'rollout.close', { note: 'Back to paper' }, 'missing_fields'); await ok('burook', 'rollout.close', { note: 'Back to paper', register: 'Paper request book' }); assert.ok((await db.as('emp').rpc('record_controls')).every((x) => x.source === 'Paper request book'));
  assert.equal((await release()).state, 'closed'); await no('pm', 'rollout.trainee', { person_id: P.rev, part: 'employee' }, 'invalid_transition'); assert.deepEqual(await next('it'), []);
  assert.ok((await db.as('it').rpc('search', ['First office'])).rollout.length); assert.deepEqual((await db.as('stranger').rpc('search', ['First office'])).rollout.filter((x) => x.type === 'ro_load'), []);
  assert.equal(await val(`select count(*)::int from public.form_definitions where id in ('U05','U06','U07','U08') and entry_mode = 'native'`), 4);
});

test('review: evidence files, names of every script, hidden doubles and downgrades', async () => {
  const mine = R; const base = { title: 'Second release', scope: 'Stock', build: 'b1', coordinator_id: P.pm, backup_id: P.eng }; R = (await db.as('it').ok('rollout.save', base)).release_id;
  // reading a release is no right to bring records in
  await ok('pm', 'rollout.trainee', { person_id: P.emp, part: 'employee' }); assert.equal(await count('inbox_items', `recipient_id = $1 and subject_id = $2 and title = 'You learn the new way of working'`, P.emp, R), 1);
  assert.equal(await db.as('emp').rpc('rollout_mine'), true); assert.equal(await db.as('stranger').rpc('rollout_mine'), false);
  const mb = (await item('MB01')).id; await no('emp', 'rollout.import', { item_id: mb, target: 'people', ...source, custodian_id: P.acc, key_column: 'No', expected_rows: 1, owner_id: P.emp, reviewer_id: P.rev, rows: [{ No: '1', Name: 'x' }] }, 'forbidden');
  // two Amharic names are two names
  const am = await load('MB01', 'people', [{ No: '1', Name: '\u12a0\u1260\u1260' }, { No: '2', Name: '\u12a8\u1260\u12f0' }, { No: '3', Name: '\u12a0\u1260\u1260 ' }], { source_system: 'Amharic list' }); await db.as('it').ok('rollout.map', { load_id: am, mapping: { full_name: 'Name' } });
  const [a, b, c] = await lines(am); assert.equal(b.state, 'ready', b.problem); assert.ok([a, c].some((x) => x.state === 'held')); await db.as('it').ok('rollout.stop_import', { load_id: am, reason: 'Test' });
  // records that are only linked need no meaning of columns
  const k = await load('MB03', 'linked', [{ No: 'D1' }], { source_system: 'File room 2' }); assert.doesNotMatch((await db.as('rev').rpc('get_import', [k])).blocks.join(' '), /no meaning/); 
  // a name of one import is decided in that import only
  const n1 = await load('MB01', 'people', [{ No: '7', Name: 'Abel Worku', Division: 'North' }], { source_system: 'Shared list' }); await db.as('it').ok('rollout.map', { load_id: n1, mapping: { full_name: 'Name', primary_division_id: 'Division' } }); const al = await db.as('it').ok('rollout.alias', { load_id: n1, kind: 'division', value: 'North', division_id: await val(`select id from public.divisions where code = 'EMH'`) });
  const n2 = await load('MB01', 'people', [{ No: '8', Name: 'Saba Worku' }], { source_system: 'Shared list', owner_id: P.keep, reviewer_id: P.proc }); await refused('keep', 'rollout.alias_decide', { load_id: n2, alias_id: al.alias_id, accept: true }, 'not_found'); await db.as('acc').ok('rollout.alias_decide', { load_id: n1, alias_id: al.alias_id, accept: true });
  // who reported or owned a problem never lowers its class, also not by handing it over
  const d = (await db.as('burook').ok('rollout.defect', { release_id: R, severity: 'S2', title: 'Two owners', affected: 'Stock', role_used: 'Manager', expected: 'x', actual: 'y', impact: 'z', owner_id: P.samuel, next_review_at: at(1) })).defect_id; const g = { defect_id: d, reason: 'Smaller', next_review_at: at(1) };
  await db.as('samuel').ok('rollout.regrade', { ...g, severity: 'S2', owner_id: P.it }); await refused('samuel', 'rollout.regrade', { ...g, severity: 'S3', owner_id: P.it }, 'forbidden'); await refused('burook', 'rollout.regrade', { ...g, severity: 'S3', owner_id: P.it }, 'forbidden');
  // the checker opens the file of a check, an outsider does not
  const doc = (await db.addDocument('it', { title: 'Backup report', class_code: 'FILE.C11' })).document_id; const reads = (k) => val('select app.person_can_read_document($1, $2)', P[k], doc); assert.equal(await reads('keep'), false);
  await ok('pm', 'rollout.assign', { codes: ['MB10'], owner_id: P.it }); await ok('it', 'rollout.done', { item_id: (await item('MB10')).id, evidence: 'Report', document_id: doc, checker_id: P.keep });
  assert.equal(await reads('keep'), true); assert.equal(await reads('pm'), true); assert.equal(await reads('stranger'), false); assert.equal(await reads('emp'), false);
  // a double that the importer may not open is still named as a double, without its title
  await db.q(`update public.projects set name = 'Quiet garden' where name = 'Old Palace garden'`);
  const h = await load('MB02', 'projects', [{ No: 'Q1', Name: 'Quiet Garden', Route: 'direct' }], { source_system: 'Hidden list' }); await db.as('it').ok('rollout.map', { load_id: h, mapping: { name: 'Name', entry_route: 'Route' } }); const [w] = (await db.as('it').rpc('get_import', [h])).rows; assert.equal(w.state, 'held'); assert.equal(w.similar[0].type, 'hidden'); assert.doesNotMatch(JSON.stringify(w.similar), /Quiet/);
  assert.deepEqual((await page('emp')).blocks.G08.filter((x) => /Two owners/.test(x)), []); R = mine;
});
