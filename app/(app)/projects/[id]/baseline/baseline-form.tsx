'use client';

import * as React from 'react';
import { useRouter } from 'next/navigation';
import { runCommand } from '@/lib/actions';
import { Button } from '@/components/ui/button';
import { Field, FormActions, FormError, FormPanel, Input, Select, Textarea } from '@/components/ui/form';

export type BaselinePackage = {
  id: string; code: string; name: string; measurement: 'quantity' | 'milestone'; unit: string | null; baseline_quantity: number | null;
  weight: number; planned_start: string | null; planned_finish: string | null;
};
type Row = {
  key: string; package_id: string | null; code: string; name: string; measurement: 'quantity' | 'milestone'; unit: string; baseline_quantity: string;
  weight: string; planned_start: string; planned_finish: string; cancel: boolean;
};

export function BaselineForm({ projectId, version, packages }: { projectId: string; version: number; packages: BaselinePackage[] }) {
  const router = useRouter();
  const [rows, setRows] = React.useState<Row[]>(() => packages.map((w) => ({
    key: w.id, package_id: w.id, code: w.code, name: w.name, measurement: w.measurement, unit: w.unit ?? '',
    baseline_quantity: w.baseline_quantity != null ? String(w.baseline_quantity) : '', weight: String(w.weight),
    planned_start: w.planned_start ?? '', planned_finish: w.planned_finish ?? '', cancel: false,
  })));
  const [reason, setReason] = React.useState('');
  const [schedule, setSchedule] = React.useState('');
  const [cost, setCost] = React.useState('');
  const [technical, setTechnical] = React.useState(false);
  const [costChange, setCostChange] = React.useState(false);
  const [pending, setPending] = React.useState(false);
  const [error, setError] = React.useState<string | null>(null);

  const patch = (key: string, change: Partial<Row>) => setRows((s) => s.map((r) => (r.key === key ? { ...r, ...change } : r)));
  const total = Math.round(rows.filter((r) => !r.cancel).reduce((sum, r) => sum + (Number(r.weight) || 0), 0) * 100) / 100;

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    setError(null);
    if (total !== 100) { setError(`Package weights must total 100%. They total ${total}%.`); return; }
    setPending(true);
    try {
      const r = await runCommand('project.request_baseline_change', {
        project_id: projectId, expected_version: version, change_reason: reason, schedule_effect: schedule, cost_effect: cost,
        technical_change: technical, cost_change: costChange,
        packages: rows.map((w) => ({
          package_id: w.package_id, code: w.code.trim(), name: w.name.trim(), measurement: w.measurement, unit: w.unit.trim() || null,
          baseline_quantity: w.measurement === 'quantity' && w.baseline_quantity !== '' ? Number(w.baseline_quantity) : null,
          weight: w.cancel ? 0 : Number(w.weight) || 0, planned_start: w.planned_start || null, planned_finish: w.planned_finish || null, cancel: w.cancel,
        })),
      }, crypto.randomUUID());
      if (!r.ok) { setError(r.message); return; }
      router.push(`/approvals/${r.request_id}`);
    } catch {
      setError('The proposal was not sent. Check your connection and try again.');
    } finally {
      setPending(false);
    }
  }

  return (
    <form onSubmit={submit}>
      <FormPanel title="Work packages after the change">
      <fieldset className="min-w-0">
        <legend className="sr-only">Work packages after the change</legend>
        <ul className="-mt-4">
          {rows.map((w, i) => (
            <li key={w.key} className={`grid grid-cols-2 gap-3 border-b border-rule py-4 sm:grid-cols-6 ${w.cancel ? 'opacity-60' : ''}`}>
              <div className="sm:col-span-1"><Field id={`c${i}`} label="Code" required><Input id={`c${i}`} value={w.code} onChange={(e) => patch(w.key, { code: e.target.value })} disabled={Boolean(w.package_id)} required /></Field></div>
              <div className="order-first col-span-2 sm:order-none sm:col-span-3"><Field id={`n${i}`} label="Name" required><Input id={`n${i}`} value={w.name} onChange={(e) => patch(w.key, { name: e.target.value })} disabled={Boolean(w.package_id)} required /></Field></div>
              <div className="sm:col-span-2">
                <Field id={`m${i}`} label="Measured by">
                  <Select id={`m${i}`} value={w.measurement} onChange={(e) => patch(w.key, { measurement: e.target.value as Row['measurement'] })} disabled={Boolean(w.package_id)}>
                    <option value="quantity">Quantity</option><option value="milestone">Milestones</option>
                  </Select>
                </Field>
              </div>
              <div className="sm:col-span-1"><Field id={`w${i}`} label="Weight %" required><Input id={`w${i}`} type="number" inputMode="decimal" min={0} max={100} step="any" value={w.cancel ? '0' : w.weight} onChange={(e) => patch(w.key, { weight: e.target.value })} disabled={w.cancel} required /></Field></div>
              {w.measurement === 'quantity' ? (
                <>
                  <div className="sm:col-span-1"><Field id={`q${i}`} label="Quantity"><Input id={`q${i}`} type="number" inputMode="decimal" min={0} step="any" value={w.baseline_quantity} onChange={(e) => patch(w.key, { baseline_quantity: e.target.value })} disabled={w.cancel} required={!w.package_id} /></Field></div>
                  <div className="sm:col-span-1"><Field id={`u${i}`} label="Unit"><Input id={`u${i}`} value={w.unit} onChange={(e) => patch(w.key, { unit: e.target.value })} disabled={w.cancel} /></Field></div>
                </>
              ) : <div className="hidden sm:col-span-2 sm:block" />}
              <div className="col-span-2 sm:col-span-1"><Field id={`s${i}`} label="Planned start"><Input id={`s${i}`} type="date" value={w.planned_start} onChange={(e) => patch(w.key, { planned_start: e.target.value })} disabled={w.cancel} /></Field></div>
              <div className="col-span-2 sm:col-span-1"><Field id={`f${i}`} label="Planned finish"><Input id={`f${i}`} type="date" value={w.planned_finish} onChange={(e) => patch(w.key, { planned_finish: e.target.value })} disabled={w.cancel} /></Field></div>
              <div className="col-span-2 flex items-end">
                {w.package_id ? (
                  <label className="flex min-h-11 items-center gap-2 text-sm"><input type="checkbox" checked={w.cancel} onChange={(e) => patch(w.key, { cancel: e.target.checked })} /> Remove from scope</label>
                ) : <Button variant="quiet" size="sm" onClick={() => setRows((s) => s.filter((r) => r.key !== w.key))}>Remove</Button>}
              </div>
            </li>
          ))}
        </ul>
        <div className="flex flex-wrap items-center justify-between gap-3 pt-3">
          <Button variant="secondary" size="sm" onClick={() => setRows((s) => [...s, { key: crypto.randomUUID(), package_id: null, code: '', name: '', measurement: 'quantity', unit: '', baseline_quantity: '', weight: '', planned_start: '', planned_finish: '', cancel: false }])}>Add package</Button>
          <p className={`num text-sm font-semibold ${total === 100 ? '' : 'text-danger'}`} aria-live="polite">Weights total {total}%</p>
        </div>
      </fieldset>
      </FormPanel>

      <FormPanel>
      <Field id="reason" label="Reason for the change" required><Textarea id="reason" rows={3} value={reason} onChange={(e) => setReason(e.target.value)} required /></Field>
      <div className="grid gap-5 sm:grid-cols-2">
        <Field id="schedule" label="Effect on schedule" required><Textarea id="schedule" rows={2} value={schedule} onChange={(e) => setSchedule(e.target.value)} required /></Field>
        <Field id="cost" label="Effect on cost" required><Textarea id="cost" rows={2} value={cost} onChange={(e) => setCost(e.target.value)} required /></Field>
      </div>
      <fieldset>
        <legend className="mb-1 text-sm font-semibold">Who decides</legend>
        <p className="text-sm text-muted">Management always decides a baseline change.</p>
        <label className="flex min-h-11 items-center gap-3 text-sm"><input type="checkbox" className="shrink-0" checked={technical} onChange={(e) => setTechnical(e.target.checked)} /> Technical scope changes: add the technical authority</label>
        <label className="flex min-h-11 items-center gap-3 text-sm"><input type="checkbox" className="shrink-0" checked={costChange} onChange={(e) => setCostChange(e.target.checked)} /> Cost changes: add the financial authority</label>
      </fieldset>
      </FormPanel>
      <FormError className="mb-5">{error}</FormError>
      <FormActions>
        <Button type="submit" variant="primary" disabled={pending}>{pending ? 'Working…' : 'Send for decision'}</Button>
        <Button variant="secondary" onClick={() => router.back()}>Cancel</Button>
      </FormActions>
    </form>
  );
}
