// Renewals (Vol 09 p.9-10, p.13, p.16): verified obligations, one case per cycle, a receipt never
// renews, handover keeps the case, A02 closes and schedules in one step. H01-H20 are the
// acceptance tests of Volume 09.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createDb } from './helpers/db.mjs';
import * as f from './helpers/flows.mjs';

let db;
before(async () => {
  db = await createDb();
  await f.cast(db); // rev holds REV
  await db.addPerson('proc', 'Abel Worku', { roles: [{ role: 'PROC' }] });
  await db.addPerson('proc2', 'Ruth Bekele', { roles: [{ role: 'PROC' }] });
  await db.addPerson('doc', 'Liya Assefa', { roles: [{ role: 'DOC' }] });
  await db.addPerson('acc', 'Nahom Tadesse', { roles: [{ role: 'ACC' }] });
});
after(async () => { await db?.close(); });

const id = (k) => db.people[k].id;
const file = (who, title) => db.addDocument(who, { title, class_code: 'FILE.C02' });
const entry = (o = {}) => ({
  entity_name: 'Luxurycon', instrument_no: 'TL-2041', scope: 'Construction', date_text: '30 June 2027', expiry_date: '2027-06-30', lead_days: 30,
  checklist: 'Tax clearance\nCurrent original', ...o,
});
let n = 0;
async function register(o = {}, { by = 'proc', verify = true } = {}) {
  n += 1;
  const doc = await file(by, `Trade license ${n}`);
  const r = await db.as(by).ok('renewal.save', {
    kind: 'license', title: `Trade license ${n}`, issuing_office: 'Trade bureau', processor_id: id('proc'), backup_id: id('proc2'),
    verifier_id: id('rev'), document_id: doc.document_id, confirm_not_duplicate: true, ...entry({ instrument_no: `TL-${n}` }), ...o,
  });
  if (verify) await db.as('rev').ok('renewal.verify', { source_id: r.source_id, outcome: 'verify', source_checked: true, note: 'Compared with the original' });
  return r;
}
const row = (rid) => db.one('select *, prepare_on::text as prep, deadline::text as dl from public.renewals where id = $1', [rid]);
const kase = (rid) => db.one('select *, deadline::text as dl from public.renewal_cases where renewal_id = $1 order by opened_at desc limit 1', [rid]);
const tick = (d) => db.val('select app.renewal_tick($1::date)', [d]);
const accept = async (c, who = 'proc') => db.as(who).ok('task.acknowledge', { task_id: c.task_id });
async function opened(o) { const r = await register(o); await db.as('proc').ok('renewal.open', { renewal_id: r.renewal_id }); const c = await kase(r.renewal_id); await accept(c); return { r, c }; }
const submit = async (c, o = {}, who = 'proc') => {
  const d = await file(who, 'Replacement');
  return db.as(who).cmd('renewal.submit', { case_id: c.id, document_id: d.document_id, original_custody: 'returned_and_replaced', ...entry({ date_text: '30 June 2028', expiry_date: '2028-06-30' }), ...o });
};
const gate = async (s) => (await db.gates(s.request_id))[0].id;

test('an entry is not relied on until an independent reviewer verifies it; missing dates are never inferred (H03)', async () => {
  assert.equal((await db.as('emp').cmd('renewal.save', { kind: 'license', title: 'x', issuing_office: 'y', processor_id: id('proc'), verifier_id: id('rev'), lead_days: 30 })).code, 'forbidden');
  const bad = await db.as('proc').cmd('renewal.save', { kind: 'license', title: 'x', issuing_office: 'y', processor_id: id('emp'), verifier_id: id('rev'), lead_days: 30 });
  assert.match(bad.message, /external processor role/);
  const r = await register({ expiry_date: null }, { verify: false });
  assert.equal(r.source_state, 'incomplete');
  assert.match(r.warning, /expiry date/);
  assert.equal((await tick('2030-01-01')).opened, 0);
  assert.equal((await db.as('proc').cmd('renewal.open', { renewal_id: r.renewal_id })).code, 'policy_hold');
  const home = await db.as('proc').rpc('my_work');
  assert.ok(home.next.some((x) => x.id === r.renewal_id && /missing/.test(x.action)), 'stays visible to the processor');
  // completing it keeps the document already filed, and the proposer cannot verify it
  const again = await db.as('proc').ok('renewal.save', { renewal_id: r.renewal_id, ...entry({ instrument_no: 'TL-H3' }) });
  assert.equal(again.source_state, 'pending');
  for (const who of ['proc', 'proc2']) assert.equal((await db.as(who).cmd('renewal.verify', { source_id: again.source_id, outcome: 'verify', source_checked: true, note: 'x' })).code, 'forbidden');
  assert.equal((await db.as('rev').cmd('renewal.verify', { source_id: again.source_id, outcome: 'verify', note: 'x' })).code, 'missing_fields');
  await db.as('rev').ok('renewal.verify', { source_id: again.source_id, outcome: 'verify', source_checked: true, note: 'Checked' });
  assert.equal((await row(r.renewal_id)).prep, '2027-05-31');
  await db.as('burook').ok('renewal.end', { renewal_id: r.renewal_id, reason: 'Test entry finished' });
});

test('a duplicate reference is shown before a second obligation is created', async () => {
  const a = await register({ instrument_no: 'DUP-77' });
  const d = await db.as('proc').cmd('renewal.save', { kind: 'license', title: 'Another name', issuing_office: 'z', processor_id: id('proc'), verifier_id: id('rev'), ...entry({ instrument_no: 'dup 77' }) });
  assert.equal(d.status, 'similar_found');
  assert.equal(d.similar[0].ref, a.ref);
  await db.as('burook').ok('renewal.end', { renewal_id: a.renewal_id, reason: 'done' });
});

test('worked case: filed, handed over, wrong copy returned, correct replacement renews once', async () => {
  const r = await register();
  assert.equal((await tick('2027-05-30')).opened, 0, 'not before the preparation date');
  assert.equal((await tick('2027-05-31')).opened, 1);
  // H07: the same trigger again, and a manual opening, return the same case
  const second = await tick('2027-05-31');
  assert.deepEqual([second.opened, second.already_open, second.failed], [0, 1, 0]);
  let c = await kase(r.renewal_id);
  const manual = await db.as('proc').ok('renewal.open', { renewal_id: r.renewal_id });
  assert.equal(manual.case_id, c.id);
  assert.equal(manual.created, false);
  assert.equal(await db.val('select count(*)::int from public.tasks where recurrence_key = $1', [`renewal:${c.id}`]), 1);
  const t0 = await f.task(db, c.task_id);
  assert.equal(t0.owner_id, id('proc'));
  assert.equal(t0.reviewer_id, id('rev'));
  assert.equal(t0.due_at.toISOString(), '2027-06-30T14:00:00.000Z');

  // nothing is recorded before the assignment is accepted
  const receipt = await file('proc', 'Filing receipt');
  const filing = { case_id: c.id, application_ref: 'APP-9', document_id: receipt.document_id, next_check_at: f.inDays(5) };
  assert.equal((await db.as('proc').cmd('renewal.file', filing)).code, 'invalid_transition');
  await accept(c);

  // 2 June: the original is checked out, then kept by the office against a receipt
  const src = await db.val('select document_id from public.renewal_revisions where id = $1', [c.basis_revision_id]);
  const item = await db.as('doc').cmd('custody.deposit', { document_id: src, storage_location: 'Cabinet 1', condition: 'Good', page_count: 2 });
  assert.equal(item.ok, true, item.message);
  const out = await db.as('doc').ok('custody.move', { item_id: item.item_id, action: 'check_out', to_holder_id: id('proc'), purpose: 'Renewal', expected_return: f.inDays(10) });
  assert.equal(out.status, 'checked_out');
  assert.equal((await db.as('proc').cmd('custody.move', { item_id: item.item_id, action: 'transfer', external_party: 'Trade bureau', expected_return: f.inDays(10) })).code, 'missing_evidence');
  await db.as('proc').ok('custody.move', { item_id: item.item_id, action: 'transfer', external_party: 'Trade bureau', expected_return: f.inDays(10), document_id: receipt.document_id });

  // 4 June, H09: a receipt shows as filed and moves no verified date
  await db.as('proc').ok('renewal.file', filing);
  const visit = await db.as('proc').ok('renewal.plan_visit', { case_id: c.id, purpose: 'Collect the license', scheduled_at: f.inDays(8) });
  c = await kase(r.renewal_id);
  assert.equal(c.state, 'filed');
  assert.equal((await row(r.renewal_id)).dl, '2027-06-30');
  // 7 June: money settled, renewal unresolved
  await db.as('proc').ok('renewal.link_fee', { case_id: c.id, fee_reference: 'Advance 12' });
  assert.equal((await db.as('proc').cmd('renewal.link_fee', { case_id: c.id, fee_reference: 'Advance 12', settled: true })).code, 'forbidden');
  const accView = await db.as('acc').rpc('get_renewal_case', [c.id]);
  assert.deepEqual([accView.can.settle_fee, accView.basis, accView.originals], [true, null, []], 'finance sees the fee, not the evidence');
  assert.ok((await db.as('acc').rpc('my_work')).next.some((x) => x.id === c.id));
  await db.as('acc').ok('renewal.link_fee', { case_id: c.id, fee_reference: 'Advance 12', settled: true });
  assert.equal((await kase(r.renewal_id)).state, 'filed');
  assert.equal(await db.as('acc').rpc('get_renewal_case', [c.id]), null, 'and only while it is open');

  // 10 June, H12: the backup takes over and nothing is lost
  await db.as('burook').ok('task.transfer', { task_id: c.task_id, owner_id: id('proc2'), reason: 'Leave', handover: 'Receipt and appointment on the case' });
  assert.equal((await db.as('burook').cmd('task.transfer', { task_id: c.task_id, owner_id: id('eng'), reason: 'x', handover: 'x' })).ok, false, 'only a processor can take it');
  await accept(c, 'proc2');
  const seen = await db.as('proc2').rpc('get_renewal_case', [c.id]);
  assert.equal(seen.case.id, c.id);
  assert.equal(seen.filings[0].application_ref, 'APP-9');
  assert.equal(seen.visits[0].id, visit.visit_id);
  assert.equal(seen.originals[0].status, 'external');
  assert.equal((await db.as('proc').cmd('renewal.follow_up', { case_id: c.id, update: 'x', next_check_at: f.inDays(2) })).code, 'forbidden', 'the former processor no longer acts');

  // the task cannot be completed or cancelled around the case
  await db.as('proc2').ok('renewal.record_visit', { visit_id: visit.visit_id, outcome: 'collected', notes: 'New copy collected' });
  assert.equal((await db.as('proc2').cmd('task.submit', { task_id: c.task_id, summary: 'done', evidence: [{ document_id: receipt.document_id }] })).code, 'policy_hold');
  assert.equal((await db.as('burook').cmd('task.cancel', { task_id: c.task_id, reason: 'x', impact: 'x' })).code, 'policy_hold');

  // 14 June, H10: wrong company on the new copy
  assert.match((await submit(c, { expiry_date: '2027-06-30' }, 'proc2')).message, /later than the current one/);
  const wrong = await submit(c, { entity_name: 'Another company' }, 'proc2');
  assert.equal(wrong.ok, true, wrong.message);
  for (const who of ['proc2', 'proc', 'emp']) assert.equal((await db.decide(await gate(wrong), who)).ok, false);
  assert.equal((await db.decide(await gate(wrong), 'rev')).code, 'missing_fields', 'the holder must be confirmed');
  assert.equal((await db.decide(await gate(wrong), 'rev', 'refuse')).ok, false);
  const ret = await db.decide(await gate(wrong), 'rev', 'return', { reason: 'Names another company', correction_due: f.inDays(3) });
  assert.equal(ret.ok, true, ret.message);
  assert.equal((await kase(r.renewal_id)).state, 'returned');
  assert.equal((await row(r.renewal_id)).dl, '2027-06-30', 'the verified date is unchanged');
  assert.equal((await f.task(db, c.task_id)).state, 'correction');

  // 17 June: the correct replacement renews, schedules and closes together
  const right = await submit(c, {}, 'proc2');
  assert.equal(right.ok, true, right.message);
  const view = await db.as('rev').rpc('get_renewal_case', [c.id]);
  assert.equal(view.review.gates[0].can_decide, true);
  assert.equal((await db.as('rev').q('select id from public.documents where id = $1', [view.replacements[0].document_id])).length, 1, 'the verifier can open the replacement');
  const yes = await db.decide(await gate(right), 'rev', 'approve', { correct_holder: true });
  assert.equal(yes.ok, true, yes.message);
  const done = await row(r.renewal_id);
  assert.deepEqual([done.dl, done.prep], ['2028-06-30', '2028-05-31']);
  c = await kase(r.renewal_id);
  assert.equal(c.state, 'renewed');
  assert.equal((await f.task(db, c.task_id)).state, 'closed');
  assert.equal(await db.val(`select count(*)::int from public.timers where subject_id in ($1, $2) and state = 'pending'`, [c.id, c.task_id]), 0);
  assert.equal(await db.val(`select count(*)::int from public.renewal_revisions where case_id = $1`, [c.id]), 2, 'the faulty copy stays on record');

  // DOC confirms the originals separately, from the case facts only
  assert.ok((await db.as('doc').rpc('my_work')).next.some((x) => x.id === c.id));
  const docView = await db.as('doc').rpc('get_renewal_case', [c.id]);
  assert.equal(docView.basis, null);
  assert.deepEqual(docView.filings, []);
  assert.equal((await db.as('proc2').cmd('renewal.confirm_custody', { case_id: c.id, disposition: 'x' })).code, 'forbidden');
  await db.as('doc').ok('renewal.confirm_custody', { case_id: c.id, disposition: 'Old original kept by the bureau, new one in cabinet 1' });
  assert.equal(await db.as('doc').rpc('get_renewal_case', [c.id]), null, 'no standing access to the case');

  // the closed work cannot be reopened, and the next cycle is a different case
  assert.equal((await db.as('burook').cmd('task.reopen', { task_id: c.task_id, failed_criterion: 'x', due_at: f.inDays(2) })).code, 'policy_hold');
  assert.equal((await tick('2028-05-30')).opened, 0);
  assert.equal((await tick('2028-05-31')).opened, 1);
  assert.notEqual((await kase(r.renewal_id)).id, c.id);
  await db.as('burook').ok('renewal.end', { renewal_id: r.renewal_id, reason: 'Test finished' });
});

test('H08: with nobody available the case stays visible, keeps its deadline and waits for management', async () => {
  const r = await register();
  await db.q(`update public.people set status = 'suspended' where id in ($1, $2)`, [id('proc'), id('proc2')]);
  try {
    await tick('2027-06-02');
    const c = await kase(r.renewal_id);
    assert.equal(c.task_id, null);
    assert.equal(c.dl, '2027-06-30');
    assert.equal(await db.val(`select count(*)::int from public.exceptions where subject_id = $1 and kind = 'renewal_uncovered' and state = 'open'`, [c.id]), 1);
    await tick('2027-06-03');
    assert.equal(await db.val('select count(*)::int from public.renewal_cases where renewal_id = $1', [r.renewal_id]), 1);
  } finally { await db.q(`update public.people set status = 'active' where id in ($1, $2)`, [id('proc'), id('proc2')]); }
  const c = await kase(r.renewal_id);
  assert.equal((await db.as('proc').cmd('renewal.assign', { case_id: c.id, processor_id: id('proc') })).code, 'forbidden');
  await db.as('samuel').ok('renewal.assign', { case_id: c.id, processor_id: id('proc') });
  assert.equal(await db.val(`select state from public.exceptions where subject_id = $1 and kind = 'renewal_uncovered'`, [c.id]), 'resolved');
});

test('an unavailable processor is covered by the authorised backup', async () => {
  const r = await register();
  await db.q(`update public.people set status = 'suspended' where id = $1`, [id('proc')]);
  try { await tick('2027-06-02'); } finally { await db.q(`update public.people set status = 'active' where id = $1`, [id('proc')]); }
  assert.equal((await kase(r.renewal_id)).processor_id, id('proc2'));
});

test('H11: a corrected expiry moves the open case and cancels obsolete reminders', async () => {
  const { r, c } = await opened();
  const old = (await db.q(`select id from public.timers where subject_id in ($1, $2) and clock in ('deadline', 'delivery') and state = 'pending'`, [c.id, c.task_id])).map((x) => x.id);
  assert.ok(old.length >= 4);
  const s = await db.as('proc').ok('renewal.save', { renewal_id: r.renewal_id, ...entry({ instrument_no: 'TL-H11', expiry_date: '2027-08-15', date_text: '15 August 2027' }) });
  assert.equal((await kase(r.renewal_id)).dl, '2027-06-30', 'the verified date holds until the correction is verified');
  await db.as('rev').ok('renewal.verify', { source_id: s.source_id, outcome: 'verify', source_checked: true, note: 'Misread month' });
  const now = await kase(r.renewal_id);
  assert.equal(now.id, c.id);
  assert.equal(now.dl, '2027-08-15');
  assert.equal(await db.val(`select count(*)::int from public.timers where id = any($1) and state = 'pending'`, [old]), 0);
  assert.equal((await f.task(db, c.task_id)).due_at.toISOString(), '2027-08-15T14:00:00.000Z');
  assert.equal((await tick('2027-08-01')).failed, 0);
  assert.equal(await db.val('select count(*)::int from public.renewal_cases where renewal_id = $1', [r.renewal_id]), 1);
  assert.ok(await db.val(`select count(*)::int from public.events where subject_id = $1 and action = 'A01.OPEN'`, [c.id]) === 1, 'earlier events stay');
});

test('a deadline missed during an outage is opened late and flagged', async () => {
  const r = await register({ expiry_date: '2026-12-01', date_text: '1 December 2026' });
  const c = await kase(r.renewal_id); // verification of an already due date opens it at once
  assert.ok(c.task_id);
  assert.equal(await db.val(`select count(*)::int from public.exceptions where subject_id = $1 and kind = 'renewal_deadline_missed' and state = 'open'`, [c.id]), 1);
  const run = (await db.service().q('select public.worker_tick() as r'))[0].r;
  assert.equal(run.error, undefined, run.error);
  assert.equal(run.renewals.failed, 0);
});

test('a filing deadline earlier than the expiry drives preparation; a non-expiring record gets a review date', async () => {
  const a = await register({ filing_deadline: '2027-06-10' });
  assert.deepEqual([(await row(a.renewal_id)).dl, (await row(a.renewal_id)).prep], ['2027-06-10', '2027-05-11']);
  const b = await register({ non_expiring: true, expiry_date: null, date_text: null, applicability: 'Issued without expiry', next_review_on: '2027-09-30' });
  assert.equal((await row(b.renewal_id)).dl, '2027-09-30');
  await tick('2027-09-01');
  const c = await kase(b.renewal_id);
  assert.equal(c.occurrence, 'review');
  await accept(c);
  const s = await submit(c, { non_expiring: true, applicability: 'Confirmed by the office', next_review_on: '2028-09-30', original_custody: 'electronic' });
  assert.equal(s.ok, true, s.message);
  assert.equal((await db.decide(await gate(s), 'rev', 'approve', { correct_holder: true })).ok, true);
  assert.equal((await row(b.renewal_id)).dl, '2028-09-30');
});

test('only management ends an obligation; the open case, task and review end with it', async () => {
  const { r, c } = await opened();
  const s = await submit(c);
  assert.equal((await db.as('proc').cmd('renewal.end', { renewal_id: r.renewal_id, reason: 'x' })).code, 'forbidden');
  assert.equal((await db.as('burook').cmd('renewal.end', { renewal_id: r.renewal_id })).code, 'missing_fields');
  await db.as('burook').ok('renewal.end', { renewal_id: r.renewal_id, reason: 'Activity stopped' });
  assert.equal((await db.request(s.request_id)).state, 'cancelled');
  assert.equal((await f.task(db, c.task_id)).state, 'cancelled');
  assert.equal((await kase(r.renewal_id)).state, 'ended');
  assert.equal((await tick('2027-06-29')).failed, 0);
  assert.equal(await db.val('select count(*)::int from public.renewal_cases where renewal_id = $1', [r.renewal_id]), 1);
});

test('H17: an uninvolved colleague sees no obligation, case, document, search hit or due item', async () => {
  const { r, c } = await opened();
  const e = db.as('eng');
  for (const t of ['renewals', 'renewal_cases', 'renewal_revisions', 'renewal_filings', 'renewal_visits']) assert.deepEqual(await e.q(`select id from public.${t}`), [], t);
  assert.equal(await e.rpc('get_renewal', [r.renewal_id]), null);
  assert.equal(await e.rpc('get_renewal_case', [c.id]), null);
  assert.deepEqual((await e.rpc('renewals_overview')).items, []);
  assert.deepEqual((await e.rpc('search', ['Trade license'])).renewals, []);
  assert.deepEqual((await e.rpc('search', ['Trade license'])).documents, []);
  assert.equal((await e.cmd('renewal.link_fee', { case_id: c.id, fee_reference: 'x' })).code, 'not_found');
  await assert.rejects(e.q(`update public.renewals set title = 'x'`), /permission denied/);
  await assert.rejects(e.q('select app.renewal_tick(null)'), /permission denied/);
  await assert.rejects(e.q('select app.my_work_core()'), /permission denied/);
  // the due list does not depend on the scheduler
  const list = await db.as('proc').rpc('renewals_overview');
  assert.ok(list.items.some((x) => x.id === r.renewal_id && x.case.id === c.id));
  assert.ok((await db.as('proc').rpc('search', ['Trade license'])).renewals.length > 0);
});

test('custody: one holder at a time, a return needs the condition, a loss alerts management', async () => {
  const doc = await file('proc', 'Permit original');
  const i = await db.as('proc').ok('custody.deposit', { document_id: doc.document_id, storage_location: 'Cabinet 2', condition: 'Good' });
  assert.equal((await db.as('eng').cmd('custody.move', { item_id: i.item_id, action: 'check_out', to_holder_id: id('eng'), purpose: 'x', expected_return: f.inDays(1) })).code, 'forbidden');
  await db.as('proc').ok('custody.move', { item_id: i.item_id, action: 'check_out', to_holder_id: id('proc2'), purpose: 'Bank', expected_return: f.inDays(1) });
  assert.equal((await db.as('proc').cmd('custody.move', { item_id: i.item_id, action: 'check_out', to_holder_id: id('proc'), purpose: 'x', expected_return: f.inDays(1) })).ok, false);
  assert.equal((await db.as('proc').cmd('custody.move', { item_id: i.item_id, action: 'return' })).code, 'missing_fields');
  await db.as('proc2').ok('custody.move', { item_id: i.item_id, action: 'loss', notes: 'Last seen at the bank' });
  assert.equal(await db.val(`select count(*)::int from public.exceptions where subject_id = $1 and state = 'open'`, [i.item_id]), 1);
  await db.as('proc').ok('custody.move', { item_id: i.item_id, action: 'return', condition: 'Good, 1 page' });
  assert.equal(await db.val(`select count(*)::int from public.exceptions where subject_id = $1 and state = 'open'`, [i.item_id]), 0);
  assert.ok((await db.as('doc').rpc('custody_register')).some((x) => x.id === i.item_id && x.movements.length === 4));
  await assert.rejects(db.q('delete from public.custody_movements'));
});
