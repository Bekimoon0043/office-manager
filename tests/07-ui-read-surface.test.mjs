// Every read the screens perform, run as a signed-in employee and as a manager, with exactly
// the grants and policies of the migrations. Guards against a page asking for a table, column
// or function that its role is not allowed to read.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createDb } from './helpers/db.mjs';
import * as f from './helpers/flows.mjs';

let db, ex, taskId, docId;
before(async () => {
  db = await createDb(); await f.cast(db);
  ex = await f.executingProject(db, { name: 'Read surface project', client: 'Surface client' });
  taskId = await f.activeTask(db, { project_id: ex.id });
  docId = (await db.addDocument('eng', { title: 'Site photo', class_code: 'FILE.A39', project_id: ex.id })).document_id;
});
after(async () => { await db?.close(); });

// table -> column lists exactly as the pages request them
const SELECTS = {
  daily_logs: ['*', 'id, ref, project_id, process_id, report_date, author_id, state, is_late, no_activity, work_done, received_at'],
  divisions: ['id, code, name'],
  documents: ['id, ref, title, filing_class_code, current_revision_id, created_at', 'id, ref, title, project_id, process_id, current_revision_id'],
  exceptions: ['id, kind, subject_type, subject_id, subject_ref, summary, action_needed, owner_id, state, opened_at, resolved_at, resolved_by, resolution'],
  filing_classes: ['code, short_code, label, contents, coordinating_role, scope_kind', 'code, short_code, label, contents, scope_kind, access_class'],
  form_definitions: ['*', 'id, code, title, grp, volume, control, initiator, review, entry_mode, native_path, register_code, fields, checks, filing_class_code', 'id, code, title, grp, volume, entry_mode, native_path, initiator, review, register_code'],
  form_records: ['id, ref, form_id, state, owner_id, project_id, recorded_on, follow_up_at, next_owner_id', 'id, version, state, created_by, project_id, process_id, data, evidence, notes, next_owner_id, follow_up_at, recorded_on'],
  people: ['id, full_name, job_title, primary_division_id'],
  policy_settings: ['key, value, description, status, source_ref, version, updated_by, updated_at'],
  processes: ['id, code, name, description, owner_id, backup_id, division_id, is_active'],
  project_commercials: ['currency, preliminary_value, likely_expenses'],
  projects: ['id, ref, name, stage, pm_id'],
  registers: ['code, name, owner_role, additional_columns, guard, native_path'],
  reports: ['id, scope_type, project_id, process_id, business_date, produced, current_edition, input_status, reviewer_id, reviewed_at, failure'],
  tasks: ['id, ref, title, state, kind, due_at, owner_id, creator_id, project_id, priority, updated_at'],
  work_packages: ['id, project_id, code, name, unit, measurement, state'],
  approval_requests: ['id, ref, title, state, action_code, requested_by, closed_at'],
  inbox_items: ['*'],
};

for (const who of ['emp', 'burook']) {
  test(`${who}: every table read by a page is readable with the requested columns`, async () => {
    for (const [table, lists] of Object.entries(SELECTS)) {
      for (const cols of lists) {
        await assert.doesNotReject(db.as(who).q(`select ${cols} from public.${table} limit 5`), `${table}: ${cols}`);
      }
    }
    await assert.doesNotReject(db.as(who).q(
      `select r.id, r.issue_id, i.document_id, i.ref, i.purpose, i.status
         from public.document_issue_recipients r join public.document_issues i on i.id = r.issue_id
        where r.person_id = $1 and r.acknowledged_at is null and r.ack_required limit 5`, [db.people[who].id]));
  });
}

test('the read functions behind the screens answer for an employee and a manager', async () => {
  for (const who of ['emp', 'eng', 'pm', 'burook']) {
    const me = await db.as(who).rpc('whoami');
    assert.equal(me.person.id, db.people[who].id);
    assert.ok(await db.as(who).rpc('my_work'));
    assert.ok((await db.as(who).rpc('dashboard_brief')).attention);
    const d = await db.as(who).rpc('dashboard');
    assert.ok(['company', 'division', 'personal'].includes(d.scope));
    assert.ok(await db.as(who).rpc('routing_overview'));
    assert.ok(await db.as(who).rpc('search', { p_q: 'Read surface' }));
  }
  assert.equal((await db.as('burook').rpc('dashboard')).scope, 'company');
  assert.ok((await db.as('pm').rpc('get_project', { p_id: ex.id })).project.ref);
  assert.ok((await db.as('eng').rpc('get_task', { p_id: taskId })).task.ref);
  assert.ok((await db.as('eng').rpc('get_document', { p_id: docId })).document.ref);
  assert.ok(Array.isArray(await db.as('burook').rpc('admin_people')));
  assert.ok(Array.isArray((await db.as('burook').rpc('audit_trail', { p_limit: 20, p_before: null, p_action: null })).events));
});

test('oversight reads are refused to an ordinary employee', async () => {
  await assert.rejects(db.as('emp').rpc('admin_people'));
  await assert.rejects(db.as('emp').rpc('audit_trail', { p_limit: 20, p_before: null, p_action: null }));
  await assert.rejects(db.as('emp').rpc('routing_preview', { p: { mode: 'company_pair' } }));
  // contact details and login links are not in the staff directory
  await assert.rejects(db.as('emp').q('select email from public.people limit 1'));
  await assert.rejects(db.as('emp').q('select auth_user_id from public.people limit 1'));
  // an approval's payload can carry commercial figures
  await assert.rejects(db.as('emp').q('select payload from public.approval_requests limit 1'));
  // nobody signed out reads anything
  await assert.rejects(db.anon().q('select id from public.projects limit 1'));
});

test('a catalogue form record is readable through get_form_record by its author and not by an outsider', async () => {
  await db.addPerson('outsider2', 'Lidya Haile', { division: 'AIT' });
  const def = await db.one(`select id from public.form_definitions where entry_mode = 'generic' and not needs_project and (cardinality(initiator_roles) = 0 or 'EMP' = any (initiator_roles)) order by id limit 1`);
  const saved = await db.as('emp').ok('form.save', { form_id: def.id, data: {} });
  const mine = await db.as('emp').rpc('get_form_record', { p_id: saved.record_id });
  assert.equal(mine.record.ref, saved.ref);
  assert.equal(mine.can.edit, true);
  assert.equal(await db.as('outsider2').rpc('get_form_record', { p_id: saved.record_id }), null, 'a draft is private to its author');
});
