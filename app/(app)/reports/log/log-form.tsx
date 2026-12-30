'use client';

import * as React from 'react';
import { useRouter } from 'next/navigation';
import { runCommand } from '@/lib/actions';
import type { Option } from '@/components/action';
import { Button } from '@/components/ui/button';
import { Notice } from '@/components/ui/display';
import { Field, FormActions, FormError, FormPanel, Input, Select, Textarea } from '@/components/ui/form';

type ProjectOption = { id: string; label: string; stage: string; mine: boolean };
type PackageOption = { id: string; project_id: string; label: string; unit: string; measurement: string };

const EMPTY = { location: '', shift: '', crew_total: '', work_done: '', equipment: '', materials: '', issues: '', tomorrow: '' };
const draftKey = (meId: string) => `lc-daily-log-draft:${meId}`;

export function LogForm({
  meId, today, projects, processes, packages, initialProject, initialProcess,
}: {
  meId: string; today: string; projects: ProjectOption[]; processes: Option[]; packages: PackageOption[]; initialProject: string; initialProcess: string;
}) {
  const router = useRouter();
  const [scope, setScope] = React.useState<'project' | 'process'>(initialProcess && !initialProject ? 'process' : 'project');
  const [projectId, setProjectId] = React.useState(initialProject);
  const [processId, setProcessId] = React.useState(initialProcess);
  const [date, setDate] = React.useState(today);
  const [logType, setLogType] = React.useState('site');
  const [v, setV] = React.useState(EMPTY);
  const [quantities, setQuantities] = React.useState<Record<string, string>>({});
  const [noActivity, setNoActivity] = React.useState(false);
  const [pending, setPending] = React.useState(false);
  const [error, setError] = React.useState<string | null>(null);
  const [restored, setRestored] = React.useState(false);
  const commandId = React.useRef(crypto.randomUUID());
  const set = (k: keyof typeof EMPTY) => (e: React.ChangeEvent<HTMLInputElement | HTMLTextAreaElement>) => setV((s) => ({ ...s, [k]: e.target.value }));

  // What is typed on site survives a lost connection or a closed tab until it is submitted.
  React.useEffect(() => {
    try {
      const raw = window.localStorage.getItem(draftKey(meId));
      if (!raw) return;
      const d = JSON.parse(raw) as { v?: typeof EMPTY; quantities?: Record<string, string>; projectId?: string; processId?: string; scope?: 'project' | 'process'; date?: string };
      if (d.v) { setV({ ...EMPTY, ...d.v }); setRestored(true); }
      if (d.quantities) setQuantities(d.quantities);
      if (!initialProject && !initialProcess) {
        if (d.scope) setScope(d.scope);
        if (d.projectId) setProjectId(d.projectId);
        if (d.processId) setProcessId(d.processId);
      }
    } catch { /* an unreadable draft is ignored */ }
  }, [meId, initialProject, initialProcess]);
  React.useEffect(() => {
    const t = window.setTimeout(() => {
      try {
        const hasText = Object.values(v).some((x) => x.trim() !== '') || Object.values(quantities).some((x) => x !== '');
        if (hasText) window.localStorage.setItem(draftKey(meId), JSON.stringify({ v, quantities, projectId, processId, scope, date }));
      } catch { /* storage may be unavailable */ }
    }, 400);
    return () => window.clearTimeout(t);
  }, [v, quantities, projectId, processId, scope, date, meId]);

  const project = projects.find((p) => p.id === projectId);
  const projectPackages = packages.filter((w) => w.project_id === projectId && w.measurement === 'quantity');
  const mayConfirmNone = scope === 'project' ? Boolean(project?.mine) : true;

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    setError(null);
    setPending(true);
    try {
      const r = await runCommand('log.submit', {
        project_id: scope === 'project' ? projectId : null, process_id: scope === 'process' ? processId : null,
        report_date: date, log_type: scope === 'process' ? 'office' : logType, no_activity: noActivity,
        location: v.location || null, shift: v.shift || null, crew_total: v.crew_total === '' ? null : Number(v.crew_total),
        work_done: noActivity ? null : v.work_done, equipment: v.equipment || null, materials: v.materials || null,
        issues: v.issues || null, tomorrow: v.tomorrow || null,
        quantities: noActivity ? [] : Object.entries(quantities).filter(([id, q]) => q !== '' && projectPackages.some((w) => w.id === id)).map(([package_id, q]) => ({ package_id, quantity: Number(q) })),
        captured_at: new Date().toISOString(),
      }, commandId.current);
      if (!r.ok) { if (r.code !== 'unavailable') commandId.current = crypto.randomUUID(); setError(r.message); return; }
      try { window.localStorage.removeItem(draftKey(meId)); } catch { /* ignore */ }
      router.push(`/reports/logs/${r.log_id}`);
    } catch {
      setError('The log was not sent. Your entry is kept on this device. Check your connection and try again.');
    } finally {
      setPending(false);
    }
  }

  return (
    <form className="max-w-3xl" onSubmit={submit}>
      {restored ? <Notice tone="info">An unsent entry was restored from this device.</Notice> : null}
      <FormPanel>
      <fieldset>
        <legend className="mb-2 text-sm font-semibold">This log is for</legend>
        <div className="flex flex-wrap gap-x-6">
          <label className="flex min-h-11 items-center gap-2 text-sm"><input type="radio" name="scope" checked={scope === 'project'} onChange={() => setScope('project')} /> A project</label>
          <label className="flex min-h-11 items-center gap-2 text-sm"><input type="radio" name="scope" checked={scope === 'process'} onChange={() => setScope('process')} /> A company process</label>
        </div>
      </fieldset>
      <div className="grid gap-5 sm:grid-cols-2">
        {scope === 'project' ? (
          <Field id="project" label="Project" required>
            <Select id="project" value={projectId} onChange={(e) => setProjectId(e.target.value)} required>
              <option value="">Choose…</option>
              {projects.map((p) => <option key={p.id} value={p.id}>{p.label}</option>)}
            </Select>
          </Field>
        ) : (
          <Field id="process" label="Company process" required>
            <Select id="process" value={processId} onChange={(e) => setProcessId(e.target.value)} required>
              <option value="">Choose…</option>
              {processes.map((p) => <option key={p.value} value={p.value}>{p.label}</option>)}
            </Select>
          </Field>
        )}
        <Field id="date" label="Day" required help="A log entered after the day's report was produced is added to it as a dated amendment.">
          <Input id="date" type="date" value={date} max={today} onChange={(e) => setDate(e.target.value)} required aria-describedby="date-help" />
        </Field>
      </div>

      {mayConfirmNone ? (
        <label className="flex min-h-11 items-start gap-3 text-sm">
          <input type="checkbox" className="mt-0.5" checked={noActivity} onChange={(e) => setNoActivity(e.target.checked)} />
          <span><span className="font-semibold">No activity on this day</span><span className="block text-muted">Confirmed by the project owner or process owner. Recorded as a deliberate statement, not as a missing update.</span></span>
        </label>
      ) : null}

      </FormPanel>

      {!noActivity ? (
        <>
          <FormPanel title="Work completed">
          {scope === 'project' ? (
            <div className="grid grid-cols-2 gap-x-4 gap-y-5">
              <Field id="log_type" label="Type">
                <Select id="log_type" value={logType} onChange={(e) => setLogType(e.target.value)}>
                  <option value="site">Site</option><option value="installation">Installation</option><option value="production">Production</option><option value="office">Office</option>
                </Select>
              </Field>
              <Field id="location" label="Location"><Input id="location" value={v.location} onChange={set('location')} /></Field>
              <Field id="shift" label="Shift"><Input id="shift" value={v.shift} onChange={set('shift')} /></Field>
              <Field id="crew_total" label="People on site"><Input id="crew_total" type="number" min={0} inputMode="numeric" value={v.crew_total} onChange={set('crew_total')} /></Field>
            </div>
          ) : null}
          <Field id="work_done" label="Work completed" required><Textarea id="work_done" rows={4} value={v.work_done} onChange={set('work_done')} required /></Field>
          {scope === 'project' && projectPackages.length ? (
            <fieldset>
              <legend className="mb-3 text-sm font-semibold">Quantities done today (reported, not yet accepted)</legend>
              <div className="grid gap-5 sm:grid-cols-2">
                {projectPackages.map((w) => (
                  <Field key={w.id} id={`q-${w.id}`} label={`${w.label}${w.unit ? ` (${w.unit})` : ''}`}>
                    <Input id={`q-${w.id}`} type="number" min={0} step="any" inputMode="decimal" value={quantities[w.id] ?? ''} onChange={(e) => setQuantities((s) => ({ ...s, [w.id]: e.target.value }))} />
                  </Field>
                ))}
              </div>
            </fieldset>
          ) : null}
          {scope === 'project' ? (
            <div className="grid gap-5 sm:grid-cols-2">
              <Field id="equipment" label="Equipment used"><Textarea id="equipment" rows={2} value={v.equipment} onChange={set('equipment')} /></Field>
              <Field id="materials" label="Materials received or used"><Textarea id="materials" rows={2} value={v.materials} onChange={set('materials')} /></Field>
            </div>
          ) : null}
          </FormPanel>
          <FormPanel>
          <Field id="issues" label="Problems, delays and instructions received"><Textarea id="issues" rows={3} value={v.issues} onChange={set('issues')} /></Field>
          <Field id="tomorrow" label="Plan for the next working day"><Textarea id="tomorrow" rows={2} value={v.tomorrow} onChange={set('tomorrow')} /></Field>
          </FormPanel>
        </>
      ) : null}

      <FormError className="mb-5">{error}</FormError>
      <FormActions>
        <Button type="submit" variant="primary" size="block" disabled={pending}>{pending ? 'Sending…' : 'Submit log'}</Button>
      </FormActions>
    </form>
  );
}
