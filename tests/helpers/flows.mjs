// Reusable business flows for the acceptance tests. Every step goes through public.command()
// as the person who would really perform it.
export const inDays = (n) => new Date(Date.now() + n * 86400000).toISOString();
/** The calendar day in Addis Ababa (UTC+3), n days from now. The UTC day is wrong for three hours each night. */
export const dayIn = (n) => new Date(Date.now() + 3 * 3600000 + n * 86400000).toISOString().slice(0, 10);

export async function divisionId(db, code = 'EMH') {
  return db.val('select id from public.divisions where code = $1', [code]);
}

/** Standard cast: two managers (seeded) plus four employees. */
export async function cast(db) {
  await db.linkManagers();
  await db.addPerson('pm', 'Hana Tesfaye', { division: 'EMH' });
  await db.addPerson('eng', 'Dawit Alemu', { division: 'EMH', roles: [{ role: 'ENG' }] });
  await db.addPerson('rev', 'Meron Kebede', { division: 'CIV', roles: [{ role: 'REV' }] });
  await db.addPerson('emp', 'Selam Girma', { division: 'AIT' });
  return db.people;
}

export async function project(db, id) {
  return db.one('select * from public.projects where id = $1', [id]);
}

/** P01: an employee registers a potential project (G01). */
export async function proposePotential(db, { by = 'emp', name = 'Unity Park fountain', client = 'Unity Park Authority', profile = [] } = {}) {
  const d = await db.as(by).ok('project.save_draft', {
    name, entry_route: 'potential', purpose: 'Design and build a musical fountain', lead_division_id: await divisionId(db, 'EMH'),
    client_name: client, site_location: 'Addis Ababa', source: 'Client enquiry', delivery_profile: profile,
    currency: 'ETB', preliminary_value: 12000000,
  });
  const s = await db.as(by).ok('project.submit', { project_id: d.project_id });
  return { id: d.project_id, ref: s.ref, submit: s };
}

/** P02 → G02: management accepts pursuit and names the owner. */
export async function toPursuit(db, id, { by = 'emp', pm = 'pm' } = {}) {
  const r = await db.as(by).ok('project.request_pursuit', {
    project_id: id, pm_id: db.people[pm].id, bid_deadline: inDays(20), effort_limit: '60 working hours', deliverables: 'Technical and financial offer',
  });
  await db.decideAll(r.request_id, 'burook', 'samuel');
  return r;
}

/** E05 → G03: offer package approved by TEC and FIN, then dispatched. */
export async function toSubmitted(db, id, { pm = 'pm' } = {}) {
  const revs = [];
  for (const [cls, title] of [['FILE.P05', 'Technical offer'], ['FILE.P10', 'Estimate'], ['FILE.P11', 'Financial offer'], ['FILE.P14', 'Dispatch record']]) {
    const doc = await db.addDocument(pm, { title, class_code: cls, project_id: id });
    if (cls !== 'FILE.P14') revs.push(doc.revision_id);
  }
  const r = await db.as(pm).ok('project.request_offer_approval', { project_id: id, revision_ids: revs });
  await db.decideAll(r.request_id, 'burook', 'samuel');
  await db.as(pm).ok('project.record_submission', { project_id: id, note: 'Hand delivered' });
  return r;
}

/** Signed agreement filed, attached and verified by PM, TEC and FIN. */
export async function verifyAgreement(db, id, { pm = 'pm', by = pm } = {}) {
  const doc = await db.addDocument(by, { title: 'Signed agreement', class_code: 'FILE.A03', project_id: id });
  const a = await db.as(by).ok('project.attach_agreement', {
    project_id: id, document_id: doc.document_id, agreement_ref: 'AGR-2026-014', counterparty: 'Unity Park Authority',
    agreement_date: '2026-12-01', contract_value: 11500000, currency: 'ETB',
  });
  const checks = await db.q('select * from public.agreement_checks where agreement_id = $1', [a.agreement_id]);
  for (const c of checks) {
    const who = c.requirement === 'TEC' ? 'burook' : c.requirement === 'FIN' ? 'samuel' : pm;
    await db.as(who).ok('project.verify_agreement', { check_id: c.id, result: 'ok', notes: 'Checked against the signed copy' });
  }
  return a;
}

/** P03 → G06/G07: management activates the job. */
export async function activate(db, id, { by = 'pm', pm = 'pm' } = {}) {
  const r = await db.as(by).ok('project.request_activation', { project_id: id, pm_id: db.people[pm].id });
  await db.decideAll(r.request_id, 'burook', 'samuel');
  return r;
}

/** Work packages (weights total 100), baseline records and G10. */
export async function toExecuting(db, id, { pm = 'pm', packages } = {}) {
  const list = packages ?? [
    { code: 'WP1', name: 'Civil basin', weight: 40, measurement: 'quantity', unit: 'm3', baseline_quantity: 100 },
    { code: 'WP2', name: 'Pumps and nozzles', weight: 60, measurement: 'quantity', unit: 'set', baseline_quantity: 10 },
  ];
  const ids = [];
  for (const w of list) {
    const r = await db.as(pm).ok('package.save', { project_id: id, owner_id: db.people.eng?.id, reviewer_id: db.people[pm].id, ...w });
    ids.push(r.package_id);
  }
  await db.addDocument(pm, { title: 'Cost baseline', class_code: 'FILE.A09', project_id: id });
  await db.addDocument(pm, { title: 'Schedule', class_code: 'FILE.A48', project_id: id });
  // site works (rule B08): approved design, method and inspection plan for the released scope
  for (const [cls, title] of [['FILE.A22', 'Design'], ['FILE.A26', 'Method statement'], ['FILE.A53', 'Inspection plan']]) {
    await db.addDocument(pm, { title, class_code: cls, project_id: id });
  }
  await db.as(pm).ok('package.release', { package_id: ids[0], readiness_note: 'Site handed over' });
  await db.as(pm).ok('project.start', { project_id: id });
  return ids;
}

/** A complete external project in execution. Returns { id, ref, packages }. */
export async function executingProject(db, opts = {}) {
  const p = await proposePotential(db, opts);
  await toPursuit(db, p.id, opts);
  await verifyAgreement(db, p.id, opts);
  await activate(db, p.id, opts);
  const packages = await toExecuting(db, p.id, opts);
  return { ...p, packages };
}

/** P06: assign a controlled task inside a project and take it to "active". */
export async function activeTask(db, { project_id, package_id = null, by = 'pm', owner = 'eng', reviewer = 'pm', title = 'Install pump set', final_authority = null, evidence_required = true } = {}) {
  const d = await db.as(by).ok('task.save_draft', { title, project_id, work_package_id: package_id, intended_result: 'Installed and tested', kind: 'controlled' });
  await db.as(by).ok('task.assign', {
    task_id: d.task_id, owner_id: db.people[owner].id, reviewer_id: reviewer ? db.people[reviewer].id : null, due_at: inDays(5),
    acceptance_checklist: 'Pressure test passed\nPhotos attached', final_authority, evidence_required,
  });
  await db.as(owner).ok('task.acknowledge', { task_id: d.task_id });
  await db.as(owner).ok('task.start', { task_id: d.task_id });
  return d.task_id;
}

export async function task(db, id) {
  return db.one('select * from public.tasks where id = $1', [id]);
}
