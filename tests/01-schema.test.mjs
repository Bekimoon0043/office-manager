// Schema, reference data and the security baseline.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { createDb } from './helpers/db.mjs';

let db;
before(async () => { db = await createDb(); await db.linkManagers(); });
after(async () => { await db?.close(); });

test('all migrations apply and reference data matches the Volume 18 catalogue', async () => {
  assert.equal(await db.val('select count(*)::int from public.form_definitions'), 168);
  assert.equal(await db.val('select count(*)::int from public.filing_classes'), 99);
  assert.equal(await db.val('select count(*)::int from public.registers'), 15);
  assert.equal(await db.val('select count(*)::int from public.roles'), 19);
  assert.equal(await db.val(`select count(*)::int from public.divisions where kind = 'division'`), 3);
  const modes = await db.q('select entry_mode, count(*)::int n from public.form_definitions group by 1');
  assert.deepEqual(Object.fromEntries(modes.map((m) => [m.entry_mode, m.n])), { native: 131, generic: 26, system: 11 });
});

test('every action code used by the engine is in the action catalogue', async () => {
  for (const code of ['A05', 'A06', 'A11', 'P02', 'P03', 'P04', 'P09', 'P10', 'P11', 'P12', 'E03', 'E05', 'E12', 'D05', 'G15', 'PAUSE', 'FORM']) {
    assert.equal(await db.val('select count(*)::int from public.actions where code = $1', [code]), 1, code);
  }
});

test('default authority pair: Burook = TEC, Samuel = FIN, both MGT', async () => {
  const tec = await db.one(`select * from app.resolve_authority('TEC', null, null, now())`);
  const fin = await db.one(`select * from app.resolve_authority('FIN', null, null, now())`);
  assert.equal(tec.holder_id, db.people.burook.id);
  assert.equal(fin.holder_id, db.people.samuel.id);
  assert.equal(tec.status, 'ok');
  const who = await db.as('burook').rpc('whoami');
  assert.equal(who.is_mgt, true);
  assert.equal(who.is_tec, true);
  assert.equal(who.is_fin, false);
});

test('every table has row level security enabled', async () => {
  const open = await db.q(`select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
                            where n.nspname = 'public' and c.relkind = 'r' and not c.relrowsecurity`);
  assert.deepEqual(open, []);
});

test('no API role can write a business table or call an internal function directly', async () => {
  const writable = await db.q(`
    select table_name, privilege_type, grantee from information_schema.role_table_grants
     where table_schema = 'public' and grantee in ('anon', 'authenticated', 'PUBLIC')
       and privilege_type in ('INSERT', 'UPDATE', 'DELETE', 'TRUNCATE')`);
  assert.deepEqual(writable, []);
  const anonTables = await db.q(`select table_name from information_schema.role_table_grants
                                  where table_schema = 'public' and grantee = 'anon'`);
  assert.deepEqual(anonTables, []);
  // functions an employee session may execute in the exposed schema: the command entry point and reads only
  const callable = await db.q(`
    select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and has_function_privilege('authenticated', p.oid, 'execute') order by 1`);
  assert.deepEqual(callable.map((r) => r.proname), ['admin_people', 'assist_home', 'assist_recovery', 'assist_setup', 'audit_trail', 'bidding_home', 'buy_page', 'buying_choices', 'buying_overview',
    'com_page', 'command', 'contract_choices', 'contracts_overview', 'custody_register', 'dashboard', 'dashboard_brief', 'defect_for_task', 'document_choices',
    'document_readings', 'engineering_locate', 'estate_home', 'events_home', 'figures', 'get_answer', 'get_approval', 'get_buy_budget', 'get_buy_case',
    'get_buy_order', 'get_buy_payment', 'get_buy_request', 'get_buy_round', 'get_buy_shipment', 'get_buy_supplier', 'get_com_cert', 'get_com_claim', 'get_com_clock',
    'get_com_contract', 'get_com_event', 'get_com_notice', 'get_com_variation', 'get_correction', 'get_customer', 'get_defect', 'get_document', 'get_document_basis',
    'get_engineering', 'get_estate_unit', 'get_event', 'get_export', 'get_figure', 'get_form_record', 'get_growth', 'get_growth_unit', 'get_import',
    'get_inspection', 'get_intake', 'get_listing', 'get_lot', 'get_office_case', 'get_paper', 'get_product', 'get_product_incident', 'get_product_release',
    'get_project', 'get_project_buying', 'get_project_contracts', 'get_project_stock', 'get_reading', 'get_release', 'get_release_defect', 'get_release_item', 'get_renewal',
    'get_renewal_case', 'get_report', 'get_review', 'get_review_challenge', 'get_space', 'get_stock_case', 'get_stock_change', 'get_stock_count', 'get_stock_demand',
    'get_stock_issue', 'get_stock_item', 'get_stock_place', 'get_stock_service', 'get_stock_supply', 'get_stock_transfer', 'get_stock_unit', 'get_submittal', 'get_task',
    'get_work_front', 'get_workshop_definition', 'get_workshop_order', 'growth_home', 'growth_locate', 'growth_mine', 'growth_page', 'last_backup', 'my_answers', 'my_results', 'my_work',
    'offer_checks', 'office_calendar', 'office_home', 'office_list', 'office_people', 'office_readable', 'office_setup', 'office_staff_file', 'office_visit_choices',
    'open_file', 'products_home', 'project_progress_history', 'quality_overview', 'record_controls', 'release_evidence', 'renewals_overview', 'report_corrections_page', 'report_explanation',
    'report_service', 'reports_home', 'rollout_home', 'rollout_mine', 'routing_overview', 'routing_preview', 'scan_stock', 'search', 'spaces_home',
    'staff_paper_person', 'stock_choices', 'stock_overview', 'whoami', 'workshop_choices', 'workshop_home', 'workshop_trace']);
  const anonCallable = await db.q(`
    select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname in ('public', 'app') and has_function_privilege('anon', p.oid, 'execute')`);
  assert.deepEqual(anonCallable, []);
});

test('direct writes and internal calls are refused for a signed-in manager', async () => {
  const b = db.as('burook');
  await assert.rejects(b.q(`insert into public.projects (name, entry_route, creator_id) values ('x', 'potential', $1)`, [db.people.burook.id]), /permission denied/);
  await assert.rejects(b.q(`update public.people set full_name = 'x'`), /permission denied/);
  await assert.rejects(b.q(`delete from public.events`), /permission denied/);
  await assert.rejects(b.q(`select public.worker_tick()`), /permission denied/);
  await assert.rejects(b.q(`select public.admin_link_person($1, $1)`, [db.people.burook.id]), /permission denied/);
  await assert.rejects(b.q(`select app.op_person_save($1, '{}'::jsonb)`, [db.people.burook.id]), /permission denied/);
  await assert.rejects(b.q(`select email from public.people`), /permission denied/);
  await assert.rejects(b.q(`select payload from public.approval_requests`), /permission denied/);
  await assert.rejects(b.q(`select * from public.command_log`), /permission denied/);
});

test('an unsigned or unlinked session reads nothing and cannot run commands', async () => {
  await assert.rejects(db.anon().q('select * from public.projects'), /permission denied/);
  await assert.rejects(db.anon().q(`select public.command(gen_random_uuid(), 'task.save_draft', '{}'::jsonb)`), /permission denied/);
  // a login that is not linked to an active person
  const stranger = { id: null, auth: '00000000-0000-4000-8000-000000000001', name: 'Stranger' };
  await db.q('insert into auth.users (id, email) values ($1, $2)', [stranger.auth, 'stranger@example.test']);
  const s = db.as(stranger);
  assert.deepEqual(await s.q('select id from public.people'), []);
  assert.deepEqual(await s.q('select code from public.roles'), []);
  const r = await s.cmd('task.save_draft', { title: 'x' });
  assert.equal(r.ok, false);
  assert.equal(r.code, 'unauthenticated');
});

test('the event log is append-only even for the database owner', async () => {
  await db.as('burook').ok('task.reminder_create', { title: 'Check the append-only log' });
  await assert.rejects(db.q(`update public.events set reason = 'changed'`));
  await assert.rejects(db.q(`delete from public.events`));
});

test('no later migration replaces a command of an earlier module by accident', () => {
  const dir = new URL('../supabase/migrations/', import.meta.url), owner = new Map(), clashes = [];
  for (const file of readdirSync(dir).filter((x) => x.endsWith('.sql')).sort()) {
    const sql = readFileSync(new URL(file, dir), 'utf8');
    // a wrapper renames the earlier function first
    for (const m of sql.matchAll(/create (?:or replace )?function app\.(op_\w+)\(|alter function app\.(op_\w+)\([^)]*\) rename to (\w+)/g)) {
      if (m[2]) { owner.delete(m[2]); owner.set(m[3], file); continue; }
      if (owner.has(m[1]) && owner.get(m[1]) !== file) clashes.push(`${m[1]}: ${owner.get(m[1])} and ${file}`);
      owner.set(m[1], file);
    }
  }
  // two commands were rewritten on purpose, with the same meaning
  assert.deepEqual(clashes.map((x) => x.split(':')[0]), ['op_document_link', 'op_report_review']);
});
