'use client';

import * as React from 'react';
import { useRouter } from 'next/navigation';
import { runCommand } from '@/lib/actions';
import { fromLocalInput, toLocalInput } from '@/lib/format';
import { useDirectory } from '@/components/directory';
import type { Option } from '@/components/action';
import { Button } from '@/components/ui/button';
import { Field, FormActions, FormError, FormPanel, Input, Select, Textarea } from '@/components/ui/form';

export type TaskDraft = {
  id: string; version: number; kind: 'personal' | 'controlled'; title: string; intended_result: string | null; description: string | null;
  acceptance_checklist: string | null; project_id: string | null; process_id: string | null; work_package_id: string | null;
  receiving_division_id: string | null; priority: string | null; requested_date: string | null; request_reason: string | null;
};

type Mode = 'request' | 'assign' | 'personal';

export function TaskForm({
  draft, initial, projects, processes, packages, mayAssignAnywhere,
}: {
  draft: TaskDraft | null;
  initial: { project_id: string; work_package_id: string; linked_task_id: string };
  projects: Option[]; processes: Option[]; packages: Array<Option & { project_id: string }>; mayAssignAnywhere: boolean;
}) {
  const router = useRouter();
  const directory = useDirectory();
  const [mode, setMode] = React.useState<Mode>(draft?.kind === 'personal' ? 'personal' : 'request');
  const [v, setV] = React.useState({
    title: draft?.title ?? '',
    intended_result: draft?.intended_result ?? '',
    description: draft?.description ?? '',
    acceptance_checklist: draft?.acceptance_checklist ?? '',
    scope: draft?.process_id ? 'process' : 'project',
    project_id: draft?.project_id ?? initial.project_id,
    process_id: draft?.process_id ?? '',
    work_package_id: draft?.work_package_id ?? initial.work_package_id,
    receiving_division_id: draft?.receiving_division_id ?? '',
    priority: draft?.priority ?? 'normal',
    requested_date: toLocalInput(draft?.requested_date),
    request_reason: draft?.request_reason ?? '',
    owner_id: '',
    reviewer_id: '',
    due_at: '',
    final_authority: '',
    reminder_due: '',
  });
  const [pending, setPending] = React.useState(false);
  const [error, setError] = React.useState<string | null>(null);
  const [similar, setSimilar] = React.useState<Array<Record<string, string>> | null>(null);
  // the draft is created once; later attempts update the same draft instead of creating another
  const saved = React.useRef<{ id: string; version: number } | null>(draft ? { id: draft.id, version: draft.version } : null);
  const ids = React.useRef({ save: crypto.randomUUID(), next: crypto.randomUUID() });
  const set = (k: keyof typeof v) => (e: React.ChangeEvent<HTMLInputElement | HTMLTextAreaElement | HTMLSelectElement>) => setV((s) => ({ ...s, [k]: e.target.value }));
  const projectPackages = packages.filter((p) => p.project_id === v.project_id);

  async function submit(action: 'draft' | 'send', confirmNotDuplicate = false) {
    setPending(true);
    setError(null);
    try {
      if (mode === 'personal') {
        const r = await runCommand('task.reminder_create', { title: v.title, description: v.description || null, due_at: fromLocalInput(v.reminder_due) }, ids.current.save);
        if (!r.ok) { setError(r.message); return; }
        router.push(`/tasks/${r.task_id}`);
        return;
      }
      const save = await runCommand('task.save_draft', {
        task_id: saved.current?.id, expected_version: saved.current?.version, kind: 'controlled',
        title: v.title, intended_result: v.intended_result || null, description: v.description || null,
        acceptance_checklist: v.acceptance_checklist || null,
        project_id: v.scope === 'project' ? v.project_id || null : null,
        process_id: v.scope === 'process' ? v.process_id || null : null,
        work_package_id: v.scope === 'project' ? v.work_package_id || null : null,
        receiving_division_id: v.receiving_division_id || null, priority: v.priority,
        requested_date: fromLocalInput(v.requested_date), request_reason: v.request_reason || null,
        linked_task_id: saved.current ? undefined : initial.linked_task_id || undefined,
      }, ids.current.save);
      ids.current.save = crypto.randomUUID();
      if (!save.ok) { setError(save.message); return; }
      saved.current = { id: String(save.task_id), version: Number(save.version) };
      if (action === 'draft') { router.push(`/tasks/${saved.current.id}`); return; }

      const base = { task_id: saved.current.id, expected_version: saved.current.version };
      const next = mode === 'assign'
        ? await runCommand('task.assign', {
            ...base, owner_id: v.owner_id || null, reviewer_id: v.reviewer_id || null, due_at: fromLocalInput(v.due_at),
            final_authority: v.final_authority || null, acceptance_checklist: v.acceptance_checklist || null,
          }, ids.current.next)
        : await runCommand('task.request', { ...base, confirm_not_duplicate: confirmNotDuplicate }, ids.current.next);
      ids.current.next = crypto.randomUUID();
      if (!next.ok) {
        setError(`${next.message} Your entry is saved as a draft.`);
        return;
      }
      if (next.status === 'similar_found' && Array.isArray(next.similar)) { setSimilar(next.similar as Array<Record<string, string>>); return; }
      router.push(`/tasks/${saved.current.id}`);
    } catch {
      setError('The task could not be saved. Check your connection and try again.');
    } finally {
      setPending(false);
    }
  }

  const modes: Array<{ key: Mode; label: string; help: string }> = [
    { key: 'request', label: 'Request work', help: 'The receiving lead confirms priority, owner and due time.' },
    { key: 'assign', label: 'Assign work', help: mayAssignAnywhere ? 'Name the owner and the due time now.' : 'For work you lead: your project, division or process.' },
    { key: 'personal', label: 'Personal reminder', help: 'Only for yourself. It does not change anyone else’s workload.' },
  ];

  return (
    <form onSubmit={(e) => { e.preventDefault(); void submit('send'); }}>
      <FormPanel>
      {!draft ? (
        <fieldset>
          <legend className="mb-2 text-sm font-semibold">What kind of task is this?</legend>
          <div className="grid gap-2 sm:grid-cols-3">
            {modes.map((m) => (
              <label key={m.key} className={`flex min-h-11 cursor-pointer gap-3 rounded-sm border px-3 py-3 ${mode === m.key ? 'border-brand bg-brand-soft' : 'border-control hover:bg-ground'}`}>
                <input type="radio" name="mode" className="mt-0.5 shrink-0" checked={mode === m.key} onChange={() => setMode(m.key)} />
                <span className="text-sm"><span className="font-semibold">{m.label}</span><span className="block text-muted">{m.help}</span></span>
              </label>
            ))}
          </div>
        </fieldset>
      ) : null}

      <Field id="title" label="Title" required help="The result in a few words."><Input id="title" value={v.title} onChange={set('title')} required maxLength={200} aria-describedby="title-help" /></Field>

      {mode === 'personal' ? (
        <>
          <Field id="description" label="Note"><Textarea id="description" value={v.description} onChange={set('description')} /></Field>
          <Field id="reminder_due" label="Due"><Input id="reminder_due" type="datetime-local" value={v.reminder_due} onChange={set('reminder_due')} /></Field>
        </>
      ) : (
        <>
          <Field id="intended_result" label="Intended result" help="What will exist when this is done."><Textarea id="intended_result" value={v.intended_result} onChange={set('intended_result')} aria-describedby="intended_result-help" /></Field>
          <Field id="description" label="Details"><Textarea id="description" value={v.description} onChange={set('description')} /></Field>
          <div className="grid gap-5 sm:grid-cols-2">
            <Field id="scope" label="Belongs to" required>
              <Select id="scope" value={v.scope} onChange={set('scope')}>
                <option value="project">A project</option>
                <option value="process">A company process</option>
              </Select>
            </Field>
            {v.scope === 'project' ? (
              <Field id="project_id" label="Project" required>
                <Select id="project_id" value={v.project_id} onChange={(e) => setV((s) => ({ ...s, project_id: e.target.value, work_package_id: '' }))} required>
                  <option value="">Choose…</option>
                  {projects.map((p) => <option key={p.value} value={p.value}>{p.label}</option>)}
                </Select>
              </Field>
            ) : (
              <Field id="process_id" label="Process" required>
                <Select id="process_id" value={v.process_id} onChange={set('process_id')} required>
                  <option value="">Choose…</option>
                  {processes.map((p) => <option key={p.value} value={p.value}>{p.label}</option>)}
                </Select>
              </Field>
            )}
          </div>
            {v.scope === 'project' && projectPackages.length ? (
              <Field id="work_package_id" label="Work package" help="Needed for work that counts toward project progress.">
                <Select id="work_package_id" value={v.work_package_id} onChange={set('work_package_id')} aria-describedby="work_package_id-help">
                  <option value="">None</option>
                  {projectPackages.map((p) => <option key={p.value} value={p.value}>{p.label}</option>)}
                </Select>
              </Field>
            ) : null}
            <Field id="receiving_division_id" label="Receiving team" help={mode === 'request' ? 'Its lead decides on the request.' : undefined}>
              <Select id="receiving_division_id" value={v.receiving_division_id} onChange={set('receiving_division_id')}>
                <option value="">None</option>
                {directory.divisions.map((d) => <option key={d.id} value={d.id}>{d.name}</option>)}
              </Select>
            </Field>
            <Field id="priority" label="Priority">
              <Select id="priority" value={v.priority} onChange={set('priority')}>
                <option value="low">Low</option><option value="normal">Normal</option><option value="high">High</option><option value="urgent">Urgent</option>
              </Select>
            </Field>
          <Field id="acceptance_checklist" label="Acceptance checklist" required={mode === 'assign'} help="How the reviewer will tell that the work is complete. One criterion per line.">
            <Textarea id="acceptance_checklist" value={v.acceptance_checklist} onChange={set('acceptance_checklist')} required={mode === 'assign'} aria-describedby="acceptance_checklist-help" />
          </Field>

          {mode === 'request' ? (
            <>
              <Field id="requested_date" label="Needed by" help="A request, not a deadline. The lead sets the due time."><Input id="requested_date" type="datetime-local" value={v.requested_date} onChange={set('requested_date')} aria-describedby="requested_date-help" /></Field>
              <Field id="request_reason" label="Why it is needed"><Input id="request_reason" value={v.request_reason} onChange={set('request_reason')} /></Field>
            </>
          ) : (
            <div className="grid gap-5 sm:grid-cols-2">
              <Field id="owner_id" label="Accountable owner" required>
                <Select id="owner_id" value={v.owner_id} onChange={set('owner_id')} required>
                  <option value="">Choose…</option>
                  {directory.people.map((p) => <option key={p.id} value={p.id}>{p.name}{p.job_title ? ` · ${p.job_title}` : ''}</option>)}
                </Select>
              </Field>
              <Field id="due_at" label="Due" required><Input id="due_at" type="datetime-local" value={v.due_at} onChange={set('due_at')} required /></Field>
              <Field id="reviewer_id" label="Reviewer" help="Someone other than the owner. Left empty, the review goes to management.">
                <Select id="reviewer_id" value={v.reviewer_id} onChange={set('reviewer_id')} aria-describedby="reviewer_id-help">
                  <option value="">None named</option>
                  {directory.people.filter((p) => p.id !== v.owner_id).map((p) => <option key={p.id} value={p.id}>{p.name}</option>)}
                </Select>
              </Field>
              <Field id="final_authority" label="Final decision after review" help="Only when the result needs a technical or financial decision.">
                <Select id="final_authority" value={v.final_authority} onChange={set('final_authority')} aria-describedby="final_authority-help">
                  <option value="">Reviewer only</option>
                  <option value="TEC">Technical authority</option>
                  <option value="FIN">Financial authority</option>
                  <option value="TEC_FIN">Technical and financial authority</option>
                </Select>
              </Field>
            </div>
          )}
        </>
      )}

      {similar ? (
        <div role="alert" className="rounded-sm border border-warn bg-warn-soft px-3 py-3 text-sm">
          <p className="font-semibold">Similar open work already exists.</p>
          <ul className="mt-1">
            {similar.map((s, i) => <li key={i}><span className="num">{s.ref}</span> {s.title}{s.owner ? ` · ${s.owner}` : ''}</li>)}
          </ul>
          <div className="mt-3 flex flex-wrap gap-2">
            <Button variant="primary" disabled={pending} onClick={() => submit('send', true)}>This is different work. Send it</Button>
            <Button variant="secondary" onClick={() => router.push(`/tasks/${saved.current?.id ?? ''}`)}>Keep as draft</Button>
          </div>
        </div>
      ) : null}
      <FormError>{error}</FormError>
      </FormPanel>

      <FormActions>
        <Button type="submit" variant="primary" disabled={pending}>
          {pending ? 'Working…' : mode === 'personal' ? 'Save reminder' : mode === 'assign' ? 'Assign' : 'Send request'}
        </Button>
        {mode !== 'personal' ? <Button variant="secondary" disabled={pending} onClick={() => submit('draft')}>Save draft</Button> : null}
      </FormActions>
    </form>
  );
}
