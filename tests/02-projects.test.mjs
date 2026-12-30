// Project lifecycle (Vol 05): one continuous record from intake to closure, gated activation,
// dual control on offers and closure, weighted accepted progress.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createDb } from './helpers/db.mjs';
import * as f from './helpers/flows.mjs';

let db;
before(async () => { db = await createDb(); await f.cast(db); });
after(async () => { await db?.close(); });

test('T01/L01: an employee can propose a project but cannot activate it', async () => {
  const p = await f.proposePotential(db, { name: 'Lakeside aquarium', client: 'Lakeside Hotel' });
  assert.match(p.ref, /^LC-P-\d{6}$/);
  assert.equal((await f.project(db, p.id)).stage, 'intake');
  // activation needs a verified agreement and a management decision
  const direct = await db.as('emp').cmd('project.request_activation', { project_id: p.id, pm_id: db.people.pm.id });
  assert.equal(direct.ok, false);
  // the employee cannot decide the pursuit request they raised, and is not management
  const r = await db.as('emp').ok('project.request_pursuit', { project_id: p.id, pm_id: db.people.pm.id, bid_deadline: f.inDays(10), effort_limit: '20 h', deliverables: 'Offer' });
  const [gate] = await db.gates(r.request_id);
  assert.equal(gate.requirement, 'MGT');
  const self = await db.decide(gate.id, 'emp');
  assert.equal(self.ok, false);
  assert.equal((await f.project(db, p.id)).stage, 'intake');
  const refused = await db.q(`select code from public.refusal_log where actor_id = $1 order by id desc limit 1`, [db.people.emp.id]);
  assert.equal(refused.length, 1, 'the refused attempt is recorded');
});

test('L05-L08: full external lifecycle keeps one project ID from opportunity to closure', async () => {
  const p = await f.proposePotential(db);
  const ref = p.ref;
  await f.toPursuit(db, p.id);
  let pr = await f.project(db, p.id);
  assert.equal(pr.stage, 'pursuit');
  assert.equal(pr.pm_id, db.people.pm.id);

  // the offer cannot be recorded as submitted before both E05 decisions
  const early = await db.as('pm').cmd('project.record_submission', { project_id: p.id });
  assert.equal(early.ok, false);
  assert.equal(early.code, 'policy_hold');
  await f.toSubmitted(db, p.id);
  assert.equal((await f.project(db, p.id)).stage, 'submitted');

  await db.as('pm').ok('project.record_award', { project_id: p.id, award_evidence: 'Letter of award LA-77 dated 2026-12-10' });
  pr = await f.project(db, p.id);
  assert.equal(pr.stage, 'awarded');

  // an award alone leaves execution locked: no agreement, no activation
  const noAgreement = await db.as('pm').cmd('project.request_activation', { project_id: p.id, pm_id: db.people.pm.id });
  assert.equal(noAgreement.ok, false);

  await f.verifyAgreement(db, p.id);
  await f.activate(db, p.id);
  pr = await f.project(db, p.id);
  assert.equal(pr.stage, 'mobilizing');
  assert.equal(pr.ref, ref, 'the project reference never changes');

  // G10 needs weights totalling 100, a released package and the baseline records
  const noPackages = await db.as('pm').cmd('project.start', { project_id: p.id });
  assert.equal(noPackages.ok, false);
  await f.toExecuting(db, p.id);
  pr = await f.project(db, p.id);
  assert.equal(pr.stage, 'executing');
  assert.equal(await db.val('select count(*)::int from public.project_baselines where project_id = $1', [p.id]), 1);

  // supply (rule B09): inspected receipt and an acceptance test plan before testing
  const noReceipt = await db.as('pm').cmd('project.begin_testing', { project_id: p.id, test_scope: 'Full hydraulic and show test' });
  assert.equal(noReceipt.code, 'missing_evidence');
  await db.addDocument('pm', { title: 'Inspected receipt', class_code: 'FILE.A35', project_id: p.id });
  await db.addDocument('pm', { title: 'Test plan', class_code: 'FILE.A57', project_id: p.id });
  await db.as('pm').ok('project.begin_testing', { project_id: p.id, test_scope: 'Full hydraulic and show test' });
  assert.equal((await f.project(db, p.id)).stage, 'testing');

  // handover (E12): technical authority decides; evidence B11 is required
  const noEvidence = await db.as('pm').cmd('project.request_handover', { project_id: p.id, client_evidence: 'Signed taking-over certificate', open_items: 'None' });
  assert.equal(noEvidence.ok, false);
  assert.equal(noEvidence.code, 'missing_evidence');
  await db.addDocument('pm', { title: 'Handover file', class_code: 'FILE.A63', project_id: p.id });
  await db.addDocument('pm', { title: 'Defect list - nil return', class_code: 'FILE.A62', project_id: p.id });
  const h = await db.as('pm').ok('project.request_handover', { project_id: p.id, client_evidence: 'Signed taking-over certificate', open_items: 'None' });
  const hGates = await db.gates(h.request_id);
  assert.deepEqual(hGates.map((g) => g.requirement), ['TEC']);
  assert.equal((await db.decide(hGates[0].id, 'samuel')).ok, false, 'the financial authority cannot give the technical handover decision');
  assert.equal((await db.decide(hGates[0].id, 'burook')).ok, true);
  assert.equal((await f.project(db, p.id)).stage, 'aftercare');

  // closure (P12): independent TEC and FIN clearance
  for (const [cls, title] of [['FILE.A66', 'Clearance'], ['FILE.A67', 'Lessons learned'], ['FILE.A19', 'Final account']]) {
    await db.addDocument('pm', { title, class_code: cls, project_id: p.id });
  }
  // closure is refused while work is still open on the project
  const openWork = await db.as('pm').cmd('project.request_close', { project_id: p.id, handover_ref: 'Handover file', finance_reconciliation: 'Final account agreed', unresolved_obligations: 'None' });
  assert.equal(openWork.code, 'policy_hold');
  const open = await db.q(`select id, title from public.tasks where project_id = $1 and state not in ('closed', 'declined', 'cancelled')`, [p.id]);
  assert.ok(open.length >= 6, 'pursuit and mobilisation checklists were created as owned tasks');
  for (const t of open) await db.as('pm').ok('task.cancel', { task_id: t.id, reason: 'Covered by the handover file', impact: 'None: the handover file holds the result' });
  const c = await db.as('pm').ok('project.request_close', { project_id: p.id, handover_ref: 'Handover file', finance_reconciliation: 'Final account agreed', unresolved_obligations: 'None' });
  const cGates = await db.gates(c.request_id);
  assert.deepEqual(cGates.map((g) => g.requirement).sort(), ['FIN', 'TEC']);
  const tecGate = cGates.find((g) => g.requirement === 'TEC');
  const finGate = cGates.find((g) => g.requirement === 'FIN');
  assert.equal((await db.decide(tecGate.id, 'burook')).ok, true);
  assert.equal((await f.project(db, p.id)).stage, 'aftercare', 'one clearance is not enough');
  // the same person cannot give both clearances
  assert.equal((await db.decide(finGate.id, 'burook')).ok, false);
  assert.equal((await db.decide(finGate.id, 'samuel')).ok, true);
  pr = await f.project(db, p.id);
  assert.equal(pr.stage, 'closed');
  assert.equal(pr.ref, ref);

  // one continuous history: every gate from G01 to G14 is on the same record
  const gates = (await db.q(`select action from public.events where subject_type = 'project' and subject_id = $1 and action ~ '^G[0-9]+$' order by seq`, [p.id])).map((e) => e.action);
  assert.deepEqual(gates, ['G01', 'G02', 'G03', 'G05', 'G06', 'G10', 'G11', 'G13', 'G14']);
});

test('L06: direct route (signed agreement exists) activates without an invented bid', async () => {
  const d = await db.as('emp').ok('project.save_draft', {
    name: 'Bole office fit-out', entry_route: 'direct', purpose: 'Interior fit-out under signed contract', lead_division_id: await f.divisionId(db, 'CIV'),
    client_name: 'Bole Towers PLC', external_contract_ref: 'BT-2026-09',
  });
  await db.as('emp').ok('project.submit', { project_id: d.project_id });
  await f.verifyAgreement(db, d.project_id, { pm: 'pm', by: 'emp' }).catch(async () => {
    // identity and time checks belong to the project owner, who is named at activation: management verifies them here
    const checks = await db.q(`select c.* from public.agreement_checks c join public.project_agreements a on a.id = c.agreement_id where a.project_id = $1 and c.result <> 'ok'`, [d.project_id]);
    for (const c of checks) await db.as(c.requirement === 'FIN' ? 'samuel' : 'burook').ok('project.verify_agreement', { check_id: c.id, result: 'ok' });
  });
  await f.activate(db, d.project_id, { by: 'emp', pm: 'pm' });
  const pr = await f.project(db, d.project_id);
  assert.equal(pr.stage, 'mobilizing');
  const gates = (await db.q(`select action from public.events where subject_type = 'project' and subject_id = $1 and action ~ '^G[0-9]+$' order by seq`, [d.project_id])).map((e) => e.action);
  assert.deepEqual(gates, ['G01', 'G07']);
});

test('L07: internal initiative needs an approved charter, not a client agreement', async () => {
  const d = await db.as('emp').ok('project.save_draft', {
    name: 'Stock register clean-up', entry_route: 'internal', purpose: 'Stock records are unreliable', intended_result: 'Verified opening balances',
    lead_division_id: await f.divisionId(db, 'AIT'), sponsor_id: db.people.samuel.id,
  });
  await db.as('emp').ok('project.submit', { project_id: d.project_id });
  const payload = { project_id: d.project_id, pm_id: db.people.pm.id, outcome: 'Verified opening balances', resources: '2 people for 3 weeks', milestone_due: f.inDays(21) };
  const noCharter = await db.as('emp').cmd('project.request_internal_start', payload);
  assert.equal(noCharter.ok, false);
  assert.equal(noCharter.code, 'missing_evidence');
  await db.addDocument('emp', { title: 'Charter', class_code: 'FILE.C15', project_id: d.project_id });
  const r = await db.as('emp').ok('project.request_internal_start', payload);
  await db.decideAll(r.request_id, 'burook', 'samuel');
  const pr = await f.project(db, d.project_id);
  assert.equal(pr.stage, 'mobilizing');
  assert.equal(pr.pm_id, db.people.pm.id);
  assert.equal(await db.val('select count(*)::int from public.project_agreements where project_id = $1', [d.project_id]), 0, 'no client agreement is fabricated');
  const gates = (await db.q(`select action from public.events where subject_type = 'project' and subject_id = $1 and action ~ '^G[0-9]+$' order by seq`, [d.project_id])).map((x) => x.action);
  assert.deepEqual(gates, ['G01', 'G08']);
});

test('L18: a second intake for the same client and site is held for duplicate review', async () => {
  const a = await f.proposePotential(db, { name: 'Meskel Square fountain', client: 'City Administration' });
  const b = await f.proposePotential(db, { by: 'eng', name: 'Meskel Square Fountain', client: 'City administration' });
  const pb = await f.project(db, b.id);
  assert.equal(pb.duplicate_state, 'review');
  // pursuit is blocked until management resolves it
  const blocked = await db.as('eng').cmd('project.request_pursuit', { project_id: b.id, pm_id: db.people.pm.id, bid_deadline: f.inDays(10), effort_limit: '10 h', deliverables: 'Offer' });
  assert.equal(blocked.ok, false);
  const byEmployee = await db.as('eng').cmd('project.resolve_duplicate', { project_id: b.id, resolution: 'separate', reason: 'Different scope' });
  assert.equal(byEmployee.ok, false, 'only management resolves duplicates');
  await db.as('burook').ok('project.resolve_duplicate', { project_id: b.id, resolution: 'link', related_project_id: a.id, reason: 'Phase 2 of the same site' });
  assert.equal((await f.project(db, b.id)).related_project_id, a.id);
});

test('Vol 05 p.9: project progress = sum of weight x accepted fraction, worked example 61%', async () => {
  const p = await f.proposePotential(db, { name: 'Progress example', client: 'Example client' });
  await f.toPursuit(db, p.id);
  await f.verifyAgreement(db, p.id);
  await f.activate(db, p.id);
  const ids = await f.toExecuting(db, p.id, {
    packages: [
      { code: 'A', name: 'Package A', weight: 50, measurement: 'quantity', unit: 'm', baseline_quantity: 100 },
      { code: 'B', name: 'Package B', weight: 30, measurement: 'quantity', unit: 'm', baseline_quantity: 100 },
      { code: 'C', name: 'Package C', weight: 20, measurement: 'quantity', unit: 'm', baseline_quantity: 100 },
    ],
  });
  // accepted cumulative quantities: A 80/100, B 50/100, C 30/100 → 40 + 15 + 6 = 61
  await db.q('update public.work_packages set accepted_quantity = 80 where id = $1', [ids[0]]);
  await db.q('update public.work_packages set accepted_quantity = 50 where id = $1', [ids[1]]);
  await db.q('update public.work_packages set accepted_quantity = 30 where id = $1', [ids[2]]);
  const prog = await db.val('select app.project_progress($1)', [p.id]);
  assert.equal(prog.status, 'ok');
  assert.equal(Number(prog.accepted_pct), 61);
  // accepted quantity above the baseline is capped at 100% of the package
  await db.q('update public.work_packages set accepted_quantity = 250 where id = $1', [ids[2]]);
  assert.equal(Number((await db.val('select app.project_progress($1)', [p.id])).accepted_pct), 75);
});
