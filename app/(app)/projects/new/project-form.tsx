'use client';

import * as React from 'react';
import { useRouter } from 'next/navigation';
import { runCommand } from '@/lib/actions';
import { fromLocalInput, toLocalInput } from '@/lib/format';
import { ENTRY_ROUTES } from '@/lib/labels';
import { useDirectory } from '@/components/directory';
import { Button } from '@/components/ui/button';
import { Field, FormActions, FormError, FormPanel, Input, Select, Textarea } from '@/components/ui/form';

export type ProjectDraft = {
  id: string; version: number; name: string; entry_route: 'potential' | 'direct' | 'internal'; purpose: string | null; intended_result: string | null;
  lead_division_id: string | null; contributing_division_ids: string[] | null; delivery_profile: string[] | null; client_name: string | null;
  sponsor_id: string | null; site_location: string | null; source: string | null; external_contract_ref: string | null;
  next_required_date: string | null; urgency: string | null; deliverables: string | null;
  currency: string | null; preliminary_value: number | null; likely_expenses: number | null;
};

const PROFILES = [
  { value: 'site_works', label: 'Site works', help: 'Design, method and inspection plan are required before work starts.' },
  { value: 'supply', label: 'Equipment supply', help: 'Inspected receipt and a test plan are required before testing.' },
  { value: 'software', label: 'Software', help: 'Requirements and a tested release are required for acceptance.' },
];

export function ProjectForm({ draft }: { draft: ProjectDraft | null }) {
  const router = useRouter();
  const directory = useDirectory();
  const [v, setV] = React.useState({
    entry_route: draft?.entry_route ?? 'potential',
    name: draft?.name ?? '',
    purpose: draft?.purpose ?? '',
    intended_result: draft?.intended_result ?? '',
    lead_division_id: draft?.lead_division_id ?? '',
    client_name: draft?.client_name ?? '',
    sponsor_id: draft?.sponsor_id ?? '',
    site_location: draft?.site_location ?? '',
    source: draft?.source ?? '',
    external_contract_ref: draft?.external_contract_ref ?? '',
    next_required_date: toLocalInput(draft?.next_required_date),
    urgency: draft?.urgency ?? '',
    deliverables: draft?.deliverables ?? '',
    currency: draft?.currency ?? 'ETB',
    preliminary_value: draft?.preliminary_value?.toString() ?? '',
    likely_expenses: draft?.likely_expenses?.toString() ?? '',
  });
  const [contributing, setContributing] = React.useState<string[]>(draft?.contributing_division_ids ?? []);
  const [profile, setProfile] = React.useState<string[]>(draft?.delivery_profile ?? []);
  const [pending, setPending] = React.useState(false);
  const [error, setError] = React.useState<string | null>(null);
  const saved = React.useRef<{ id: string; version: number } | null>(draft ? { id: draft.id, version: draft.version } : null);
  const ids = React.useRef({ save: crypto.randomUUID(), submit: crypto.randomUUID() });
  const set = (k: keyof typeof v) => (e: React.ChangeEvent<HTMLInputElement | HTMLTextAreaElement | HTMLSelectElement>) => setV((s) => ({ ...s, [k]: e.target.value }));
  const toggle = (list: string[], setList: (x: string[]) => void, value: string) => setList(list.includes(value) ? list.filter((x) => x !== value) : [...list, value]);
  const route = v.entry_route;

  async function submit(action: 'draft' | 'submit') {
    setPending(true);
    setError(null);
    try {
      const save = await runCommand('project.save_draft', {
        project_id: saved.current?.id, expected_version: saved.current?.version,
        entry_route: route, name: v.name, purpose: v.purpose || null, intended_result: v.intended_result || null,
        lead_division_id: v.lead_division_id || null, contributing_division_ids: contributing.filter((d) => d !== v.lead_division_id),
        delivery_profile: profile, client_name: route === 'internal' ? null : v.client_name || null,
        sponsor_id: route === 'internal' ? v.sponsor_id || null : null, site_location: v.site_location || null, source: v.source || null,
        external_contract_ref: route === 'direct' ? v.external_contract_ref || null : null,
        next_required_date: fromLocalInput(v.next_required_date), urgency: v.urgency || null, deliverables: v.deliverables || null,
        currency: v.currency || null, preliminary_value: v.preliminary_value === '' ? null : Number(v.preliminary_value),
        likely_expenses: v.likely_expenses === '' ? null : Number(v.likely_expenses),
      }, ids.current.save);
      ids.current.save = crypto.randomUUID();
      if (!save.ok) { setError(save.message); return; }
      saved.current = { id: String(save.project_id), version: Number(save.version) };
      if (action === 'submit') {
        const sub = await runCommand('project.submit', { project_id: saved.current.id, expected_version: saved.current.version }, ids.current.submit);
        ids.current.submit = crypto.randomUUID();
        if (!sub.ok) { setError(`${sub.message} Your entry is saved as a draft.`); return; }
      }
      router.push(`/projects/${saved.current.id}`);
    } catch {
      setError('The project could not be saved. Check your connection and try again.');
    } finally {
      setPending(false);
    }
  }

  return (
    <form className="max-w-3xl" onSubmit={(e) => { e.preventDefault(); void submit('submit'); }}>
      <FormPanel>
      <fieldset>
        <legend className="mb-2 text-sm font-semibold">What is being proposed?</legend>
        <div className="overflow-hidden rounded-sm border border-rule">
          {(Object.keys(ENTRY_ROUTES) as Array<keyof typeof ENTRY_ROUTES>).map((k) => (
            <label key={k} className={`flex min-h-11 cursor-pointer items-start gap-3 border-b border-rule px-3 py-3 last:border-b-0 ${route === k ? 'bg-brand-soft' : ''}`}>
              <input type="radio" name="entry_route" className="mt-0.5 shrink-0" checked={route === k} onChange={() => setV((s) => ({ ...s, entry_route: k as typeof s.entry_route }))} />
              <span className="text-sm">
                <span className="font-semibold">{ENTRY_ROUTES[k]}</span>
                <span className="block text-muted">
                  {k === 'potential' ? 'Management decides whether to pursue it. Execution stays locked until a signed agreement is verified.'
                    : k === 'direct' ? 'A signed agreement already exists. Management verifies it and activates the job. No bid is invented.'
                      : 'Management approves a charter with a sponsor and an outcome. No client agreement is needed.'}
                </span>
              </span>
            </label>
          ))}
        </div>
      </fieldset>
      </FormPanel>

      <FormPanel title="Project">
      <Field id="name" label="Project name" required><Input id="name" value={v.name} onChange={set('name')} required maxLength={200} /></Field>
        {route !== 'internal' ? (
          <Field id="client_name" label={route === 'potential' ? 'Client or lead' : 'Client'} required><Input id="client_name" value={v.client_name} onChange={set('client_name')} required /></Field>
        ) : (
          <Field id="sponsor_id" label="Sponsor" required>
            <Select id="sponsor_id" value={v.sponsor_id} onChange={set('sponsor_id')} required>
              <option value="">Choose…</option>
              {directory.people.map((p) => <option key={p.id} value={p.id}>{p.name}</option>)}
            </Select>
          </Field>
        )}
        <Field id="site_location" label="Location" help={route === 'potential' ? 'If known.' : undefined}><Input id="site_location" value={v.site_location} onChange={set('site_location')} /></Field>
        <Field id="lead_division_id" label="Suggested lead division" required>
          <Select id="lead_division_id" value={v.lead_division_id} onChange={set('lead_division_id')} required>
            <option value="">Choose…</option>
            {directory.divisions.map((d) => <option key={d.id} value={d.id}>{d.name}</option>)}
          </Select>
        </Field>
        {route === 'direct' ? (
          <Field id="external_contract_ref" label="Agreement reference"><Input id="external_contract_ref" value={v.external_contract_ref} onChange={set('external_contract_ref')} /></Field>
        ) : (
          <Field id="source" label="Source" help="How the opportunity or idea reached Luxurycon."><Input id="source" value={v.source} onChange={set('source')} aria-describedby="source-help" /></Field>
        )}
      <Field id="purpose" label={route === 'internal' ? 'Problem to solve' : 'Objective'} required><Textarea id="purpose" value={v.purpose} onChange={set('purpose')} required /></Field>
      <Field id="intended_result" label={route === 'internal' ? 'Intended result and completion test' : 'Scope in brief'} required={route === 'internal'}>
        <Textarea id="intended_result" value={v.intended_result} onChange={set('intended_result')} required={route === 'internal'} />
      </Field>

      <fieldset>
        <legend className="mb-1 text-sm font-semibold">Other divisions that contribute</legend>
        <div className="flex flex-wrap gap-x-6">
          {directory.divisions.filter((d) => d.id !== v.lead_division_id).map((d) => (
            <label key={d.id} className="flex min-h-11 items-center gap-2 text-sm">
              <input type="checkbox" checked={contributing.includes(d.id)} onChange={() => toggle(contributing, setContributing, d.id)} /> {d.name}
            </label>
          ))}
        </div>
      </fieldset>

      <div className="grid gap-5 sm:grid-cols-2">
        <Field id="next_required_date" label={route === 'potential' ? 'Deadline or next date' : 'Next required date'}><Input id="next_required_date" type="datetime-local" value={v.next_required_date} onChange={set('next_required_date')} /></Field>
        <Field id="urgency" label="Urgency"><Input id="urgency" value={v.urgency} onChange={set('urgency')} /></Field>
      </div>
      </FormPanel>

      <FormPanel title="What will be delivered" description="Sets which records are required at the start, test and acceptance gates.">
      <fieldset>
        <legend className="sr-only">What will be delivered</legend>
        <div className="overflow-hidden rounded-sm border border-rule">
          {PROFILES.map((o) => (
            <label key={o.value} className="flex min-h-11 items-start gap-3 border-b border-rule px-3 py-2 text-sm last:border-b-0">
              <input type="checkbox" className="mt-0.5 shrink-0" checked={profile.includes(o.value)} onChange={() => toggle(profile, setProfile, o.value)} />
              <span><span className="font-semibold">{o.label}</span><span className="block text-muted">{o.help}</span></span>
            </label>
          ))}
        </div>
      </fieldset>

      <Field id="deliverables" label="Expected deliverables"><Textarea id="deliverables" value={v.deliverables} onChange={set('deliverables')} /></Field>

      </FormPanel>

      <FormPanel title="Preliminary figures (visible to management and finance only)">
      <fieldset>
        <legend className="sr-only">Preliminary figures (visible to management and finance only)</legend>
        <div className="grid gap-5 sm:grid-cols-3">
          <Field id="currency" label="Currency"><Input id="currency" value={v.currency} onChange={set('currency')} maxLength={3} /></Field>
          <Field id="preliminary_value" label="Estimated value"><Input id="preliminary_value" type="number" step="any" inputMode="decimal" value={v.preliminary_value} onChange={set('preliminary_value')} /></Field>
          <Field id="likely_expenses" label="Likely expenses"><Input id="likely_expenses" type="number" step="any" inputMode="decimal" value={v.likely_expenses} onChange={set('likely_expenses')} /></Field>
        </div>
      </fieldset>
      </FormPanel>

      <FormError className="mb-5">{error}</FormError>
      <FormActions>
        <Button type="submit" variant="primary" disabled={pending}>{pending ? 'Working…' : 'Submit intake'}</Button>
        <Button variant="secondary" disabled={pending} onClick={() => submit('draft')}>Save draft</Button>
      </FormActions>
    </form>
  );
}
