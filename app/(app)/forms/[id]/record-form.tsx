'use client';

import { roleText } from '@/lib/labels';
import * as React from 'react';
import { useRouter } from 'next/navigation';
import { runCommand } from '@/lib/actions';
import { fromLocalInput, toLocalInput } from '@/lib/format';
import { checkForm } from '@/lib/forms/checks';
import { fieldLabel } from '@/lib/forms/guide';
import type { Option } from '@/components/action';
import { CheckPanel } from '@/components/forms/check-panel';
import { useDirectory } from '@/components/directory';
import { Button } from '@/components/ui/button';
import { Field, FormActions, FormError, FormPanel, Input, Select, Textarea } from '@/components/ui/form';

type FieldDef = { key: string; label: string; type: string; required: boolean; choices: string[] };
type Gate = { requirement: string; label?: string; designated?: boolean };
export type FormDefinition = {
  id: string; code: string; title: string; fields: FieldDef[]; checks: string[]; needs_project: boolean; access_class: string;
  route: { options: Array<{ label?: string; gates: Gate[] }> };
};
export type RecordDraft = {
  id: string; version: number; state: string; project_id: string | null; process_id: string | null; data: Record<string, unknown>;
  evidence: Array<{ document_id: string; revision_id: string }>; notes: string | null; next_owner_id: string | null; follow_up_at: string | null; recorded_on: string | null;
};
type DocOption = Option & { project_id: string | null; process_id: string | null };

const NUMERIC = ['amount', 'nonnegative', 'positive', 'percent', 'signed_amount', 'integer', 'positive_integer'];
/** answers that need only a narrow box */
const SHORT = [...NUMERIC, 'date', 'timestamp', 'currency'];

export function RecordForm({
  definition, draft, projects, processes, documents, initialProject,
}: {
  definition: FormDefinition; draft: RecordDraft | null; projects: Option[]; processes: Option[]; documents: DocOption[]; initialProject: string;
}) {
  const router = useRouter();
  const directory = useDirectory();
  const options = definition.route?.options ?? [];
  const [scope, setScope] = React.useState<'project' | 'process'>(draft?.process_id ? 'process' : draft?.project_id || initialProject || definition.needs_project ? 'project' : 'process');
  const [projectId, setProjectId] = React.useState(draft?.project_id ?? initialProject);
  const [processId, setProcessId] = React.useState(draft?.process_id ?? '');
  const [data, setData] = React.useState<Record<string, string>>(() => Object.fromEntries(definition.fields.map((f) => {
    const raw = draft?.data?.[f.key];
    return [f.key, raw == null ? '' : f.type === 'timestamp' ? toLocalInput(String(raw)) : String(raw)];
  })));
  const [evidence, setEvidence] = React.useState<string[]>((draft?.evidence ?? []).map((e) => `${e.document_id}|${e.revision_id}`));
  const [notes, setNotes] = React.useState(draft?.notes ?? '');
  const [nextOwner, setNextOwner] = React.useState(draft?.next_owner_id ?? '');
  const [followUp, setFollowUp] = React.useState(toLocalInput(draft?.follow_up_at));
  const [routeChoice, setRouteChoice] = React.useState(0);
  const [reviewer, setReviewer] = React.useState('');
  const [confirmed, setConfirmed] = React.useState<boolean[]>(definition.checks.map(() => false));
  const [pending, setPending] = React.useState(false);
  const [error, setError] = React.useState<string | null>(null);
  const saved = React.useRef<{ id: string; version: number } | null>(draft ? { id: draft.id, version: draft.version } : null);

  const scopedDocs = documents.filter((d) => (scope === 'project' ? d.project_id === projectId : d.process_id === processId));
  const gates = options[routeChoice]?.gates ?? [];
  const needsReviewer = gates.some((g) => g.designated);
  const set = (key: string, value: string) => setData((s) => ({ ...s, [key]: value }));

  // the arithmetic and the dates of this entry, while it is typed
  const check = React.useMemo(() => checkForm(definition.id, definition.fields, data), [definition, data]);

  async function run(action: 'draft' | 'submit') {
    setError(null);
    if (action === 'submit' && confirmed.some((c) => !c)) { setError('Confirm each check before submitting.'); return; }
    setPending(true);
    try {
      const values: Record<string, unknown> = {};
      for (const f of definition.fields) {
        const raw = (data[f.key] ?? '').trim();
        if (raw === '') continue;
        values[f.key] = NUMERIC.includes(f.type) ? Number(raw) : f.type === 'timestamp' ? fromLocalInput(raw) : f.type === 'currency' ? raw.toUpperCase() : raw;
      }
      const save = await runCommand('form.save', {
        record_id: saved.current?.id, expected_version: saved.current?.version, form_id: definition.id,
        project_id: scope === 'project' ? projectId || null : null, process_id: scope === 'process' ? processId || null : null,
        data: values, notes: notes || null, next_owner_id: nextOwner || null, follow_up_at: fromLocalInput(followUp),
        evidence: evidence.map((x) => { const [document_id, revision_id] = x.split('|'); return { document_id, revision_id }; }),
      }, crypto.randomUUID());
      if (!save.ok) { setError(save.message); return; }
      saved.current = { id: String(save.record_id), version: Number(save.version) };
      if (action === 'submit') {
        const sub = await runCommand('form.submit', { record_id: saved.current.id, route_choice: routeChoice, reviewer_id: reviewer || null }, crypto.randomUUID());
        if (!sub.ok) { setError(`${sub.code === 'forbidden' ? roleText(sub.message) : sub.message} Your entry is saved as a draft.`); return; }
      }
      router.push(`/records/${saved.current.id}`);
    } catch {
      setError('The record could not be saved. Check your connection and try again.');
    } finally {
      setPending(false);
    }
  }

  return (
    <form className="lg:max-w-3xl" onSubmit={(e) => { e.preventDefault(); void run('submit'); }}>
      <FormPanel title="This record belongs to">
      <fieldset>
        <legend className="sr-only">This record belongs to</legend>
        <div className="flex flex-wrap gap-x-6">
          <label className="flex min-h-11 items-center gap-2 text-sm"><input type="radio" name="scope" checked={scope === 'project'} onChange={() => setScope('project')} /> A project</label>
          {!definition.needs_project ? (
            <label className="flex min-h-11 items-center gap-2 text-sm"><input type="radio" name="scope" checked={scope === 'process'} onChange={() => setScope('process')} /> A company process</label>
          ) : null}
        </div>
      </fieldset>
      {scope === 'project' ? (
        <Field id="project" label="Project" required>
          <Select id="project" value={projectId} onChange={(e) => { setProjectId(e.target.value); setEvidence([]); }} required>
            <option value="">Choose…</option>
            {projects.map((p) => <option key={p.value} value={p.value}>{p.label}</option>)}
          </Select>
        </Field>
      ) : (
        <Field id="process" label="Company process" required>
          <Select id="process" value={processId} onChange={(e) => { setProcessId(e.target.value); setEvidence([]); }} required>
            <option value="">Choose…</option>
            {processes.map((p) => <option key={p.value} value={p.value}>{p.label}</option>)}
          </Select>
        </Field>
      )}

      </FormPanel>
      <FormPanel title="Entry">
        {definition.fields.map((f) => {
          const id = `f-${f.key}`;
          const value = data[f.key] ?? '';
          let control: React.ReactNode;
          if (f.type === 'choice' && f.choices?.length) {
            control = (
              <Select id={id} value={value} onChange={(e) => set(f.key, e.target.value)} required={f.required}>
                <option value="">Choose…</option>
                {f.choices.map((c) => <option key={c} value={c}>{c}</option>)}
              </Select>
            );
          } else if (f.type === 'memo') {
            control = <Textarea id={id} rows={3} value={value} onChange={(e) => set(f.key, e.target.value)} required={f.required} />;
          } else if (f.type === 'date') {
            control = <Input id={id} type="date" value={value} onChange={(e) => set(f.key, e.target.value)} required={f.required} />;
          } else if (f.type === 'timestamp') {
            control = <Input id={id} type="datetime-local" value={value} onChange={(e) => set(f.key, e.target.value)} required={f.required} />;
          } else if (NUMERIC.includes(f.type)) {
            const integer = f.type === 'integer' || f.type === 'positive_integer';
            control = <Input id={id} type="number" inputMode={integer ? 'numeric' : 'decimal'} step={integer ? 1 : 'any'} min={f.type === 'signed_amount' || f.type === 'integer' ? undefined : 0} max={f.type === 'percent' ? 100 : undefined} value={value} onChange={(e) => set(f.key, e.target.value)} required={f.required} />;
          } else if (f.type === 'currency') {
            control = <Input id={id} value={value} onChange={(e) => set(f.key, e.target.value)} required={f.required} maxLength={3} placeholder="ETB" />;
          } else {
            control = <Input id={id} value={value} onChange={(e) => set(f.key, e.target.value)} required={f.required} />;
          }
          return <Field key={f.key} id={id} label={fieldLabel(f.label)} required={f.required} className={SHORT.includes(f.type) ? 'sm:max-w-xs' : ''}>{control}</Field>;
        })}
        <CheckPanel check={check} showMissing={false} />
        <Field id="notes" label="Notes"><Textarea id="notes" rows={2} value={notes} onChange={(e) => setNotes(e.target.value)} /></Field>
      </FormPanel>

      <FormPanel title="Evidence records">
      <fieldset className="min-w-0">
        <legend className="sr-only">Evidence records</legend>
        {scopedDocs.length === 0 ? (
          <p className="text-sm text-muted">No registered records in this scope that you can read. Add the supporting file under Documents first, then cite it here.</p>
        ) : (
          <div className="max-h-56 overflow-y-auto rounded-sm border border-rule">
            {scopedDocs.map((d) => (
              <label key={d.value} className="flex min-h-11 items-center gap-3 border-b border-rule px-3 text-sm last:border-b-0">
                <input type="checkbox" checked={evidence.includes(d.value)} onChange={() => setEvidence((s) => (s.includes(d.value) ? s.filter((x) => x !== d.value) : [...s, d.value]))} />
                {d.label}
              </label>
            ))}
          </div>
        )}
      </fieldset>

      </FormPanel>
      <FormPanel title="What happens next">
      <div className="grid gap-5 sm:grid-cols-2">
        <Field id="next_owner" label="Next owner" help="The person who must act on this record next, if anyone.">
          <Select id="next_owner" value={nextOwner} onChange={(e) => setNextOwner(e.target.value)} aria-describedby="next_owner-help">
            <option value="">Nobody</option>
            {directory.people.map((p) => <option key={p.id} value={p.id}>{p.name}</option>)}
          </Select>
        </Field>
        <Field id="follow_up" label="Follow up by"><Input id="follow_up" type="datetime-local" value={followUp} onChange={(e) => setFollowUp(e.target.value)} /></Field>
      </div>

      </FormPanel>
      {definition.checks.length ? (
        <FormPanel title="Checks before submitting">
        <fieldset>
          <legend className="sr-only">Checks before submitting</legend>
          {definition.checks.map((c, i) => (
            <label key={i} className="flex min-h-11 items-start gap-3 py-1 text-sm">
              <input type="checkbox" className="mt-0.5 shrink-0" checked={confirmed[i]} onChange={(e) => setConfirmed((s) => s.map((x, j) => (j === i ? e.target.checked : x)))} />
              {c}
            </label>
          ))}
        </fieldset>
        </FormPanel>
      ) : null}

      <FormPanel title="Review">
      <fieldset>
        <legend className="sr-only">Review</legend>
        {options.length === 0 ? (
          <p className="text-sm text-muted">This form needs no review. It is recorded when you submit it.</p>
        ) : (
          <>
            {options.length > 1 ? options.map((o, i) => (
              <label key={i} className="flex min-h-11 items-center gap-3 text-sm">
                <input type="radio" name="route" checked={routeChoice === i} onChange={() => setRouteChoice(i)} />
                {o.label ?? o.gates.map((g) => g.label ?? g.requirement).join(' + ')}
              </label>
            )) : <p className="text-sm">Decided by: <span className="font-semibold">{gates.map((g) => g.label ?? g.requirement).join(' + ')}</span></p>}
            {needsReviewer ? (
              <div className="mt-2">
                <Field id="reviewer" label="Independent reviewer" required>
                  <Select id="reviewer" value={reviewer} onChange={(e) => setReviewer(e.target.value)}>
                    <option value="">Choose…</option>
                    {directory.people.filter((p) => p.id !== directory.meId).map((p) => <option key={p.id} value={p.id}>{p.name}</option>)}
                  </Select>
                </Field>
              </div>
            ) : null}
          </>
        )}
      </fieldset>

      </FormPanel>
      {definition.access_class !== 'TEAM' ? <p className="mb-4 text-sm text-muted">This record is restricted: {definition.access_class === 'COST' ? 'finance and management' : 'named people and management'} only.</p> : null}
      <FormError className="mb-4">{error}</FormError>
      <FormActions>
        <Button type="submit" variant="primary" disabled={pending}>{pending ? 'Working…' : options.length ? 'Submit for review' : 'Record'}</Button>
        <Button variant="secondary" disabled={pending} onClick={() => run('draft')}>Save draft</Button>
      </FormActions>
    </form>
  );
}
