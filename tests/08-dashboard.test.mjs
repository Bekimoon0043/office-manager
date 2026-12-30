// The management brief: one entry per affected record, a named person who can clear it, the same
// population behind a figure and its list, and no commercial or restricted data for others.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createDb } from './helpers/db.mjs';
import * as f from './helpers/flows.mjs';

let db, ex, held, late;
const brief = (who) => db.as(who).rpc('dashboard_brief');
before(async () => {
  db = await createDb(); await f.cast(db);
  ex = await f.executingProject(db, { name: 'Brief project', client: 'Brief client' });
  held = await f.activeTask(db, { project_id: ex.id, title: 'Held work' });
  await db.as('eng').ok('task.block', { task_id: held, impact: 'Pump data missing', reason_code: 'information', explanation: 'Awaiting the data sheet',
    follow_up_owner_id: db.people.pm.id, next_check_at: f.inDays(1) });
  late = await f.activeTask(db, { project_id: ex.id, title: 'Late work' });
  await db.q(`update public.tasks set due_at = now() - interval '1 day' where id = any ($1)`, [[held, late]]);
});
after(async () => { await db?.close(); });

test('a record with several problems appears once, with every reason and the person who can clear it', async () => {
  const b = await brief('burook');
  const rows = b.attention.filter((x) => x.id === held);
  assert.equal(rows.length, 1);
  assert.equal(rows[0].holder, 'Hana Tesfaye', 'the hold is cleared by the follow-up owner, not by the waiting employee');
  assert.equal(rows[0].reasons.length, 2);
  assert.equal(rows[0].title, 'Held work');
  assert.equal(b.attention.find((x) => x.id === late).holder, 'Dawit Alemu');
  const keys = b.attention.map((x) => `${x.kind}:${x.id}`);
  assert.equal(new Set(keys).size, keys.length);
  assert.deepEqual([b.overdue_work.overdue, b.overdue_work.dated], [2, 2]);
  assert.equal(b.authority.tec.name, 'Burook Mesfin');
  assert.equal(b.authority.fin.name, 'Samuel Fissiha');
});

test('the brief shows an employee only their own population', async () => {
  const eng = await brief('eng');
  assert.equal(eng.attention.find((x) => x.id === late).mine, true);
  assert.equal(eng.overdue_work, null);
  assert.equal(eng.distribution, null);
  await db.addPerson('outsider', 'Liya Bekele', { division: 'FIN' });
  const o = await brief('outsider');
  assert.deepEqual([o.attention.length, o.changes.length, o.commercial], [0, 0, null]);
  assert.equal(await db.as('outsider').rpc('project_progress_history', { p_project: ex.id }), null);
});

test('commercial figures reach the financial authority and nobody else', async () => {
  const fin = await brief('samuel');
  assert.equal(Number(fin.commercial.find((x) => x.project_id === ex.id).contract_value), 11500000);
  for (const who of ['burook', 'pm', 'eng', 'emp']) assert.equal((await brief(who)).commercial, null, who);
  const text = JSON.stringify((await brief('eng')).changes);
  assert.ok(!text.includes('COMMERCIAL') && !text.includes('11500000'));
});

test('progress history keeps the figures each report was published with', async () => {
  const day = (n) => db.val('select (app.business_date() + $1::int)::text', [n]);
  await db.q(`update public.projects set intake_at = now() - interval '5 days' where id = $1`, [ex.id]);
  await db.q(`update public.calendars set week = (select jsonb_object_agg(d, week -> '1') from generate_series(1, 7) d)`);
  await db.val('select app.generate_daily_reports($1::date)', [await day(-2)]);
  // accepted between the two cutoffs: each report shows what counted at its own cutoff
  await db.q(`insert into public.package_history (package_id, at, accepted_quantity, baseline_quantity, weight, state) select id, app.report_cutoff(app.business_date() - 1) - interval '2 hours', 50, baseline_quantity, weight, state from public.work_packages where id = $1`, [ex.packages[0]]);
  await db.val('select app.generate_daily_reports($1::date)', [await day(-1)]);
  const h = await db.as('pm').rpc('project_progress_history', { p_project: ex.id });
  assert.deepEqual(h.map((x) => Number(x.accepted)), [0, 20]);
  const c = (await brief('burook')).coverage;
  assert.equal(c.length, 2);
  assert.ok(c[1].missing >= 1 && c[1].complete < c[1].expected && c[1].produced === c[1].expected);
  assert.ok((await brief('burook')).attention.find((x) => x.id === ex.id).reasons.some((r) => r.startsWith('Site update missing')));
});

test('the picture of open tasks counts every task once and agrees with the lists', async () => {
  const [b] = await db.q(`select count(*) filter (where kind = 'controlled')::int as company from public.tasks where state in ('assigned', 'ready', 'active', 'blocked', 'correction', 'review')`);
  const all = (x) => Object.values(x.task_split).reduce((n, v) => n + v, 0);
  const mgt = await brief('burook');
  assert.equal(all(mgt), b.company); assert.equal(mgt.task_split.late, mgt.overdue_work.overdue);
  const own = await db.val(`select count(*)::int from public.tasks t join public.people p on p.id = t.owner_id where p.id = $1 and t.state in ('assigned', 'ready', 'active', 'blocked', 'correction', 'review')`, [db.people.eng.id]);
  assert.equal(all(await brief('eng')), own);
});
