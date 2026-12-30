'use client';

import * as React from 'react';
import { useRouter } from 'next/navigation';
import { runCommand } from '@/lib/actions';
import { uploadFiles, type Option } from '@/components/action';
import { Button } from '@/components/ui/button';
import { Field, FormActions, FormError, FormPanel, Input, Select } from '@/components/ui/form';

type FilingClass = { code: string; label: string; contents: string | null; scope: string; access: string };

export function DocumentForm({
  projects, processes, classes, initialProject, initialProcess, initialClass, maxMb,
}: {
  projects: Array<Option & { stage: string }>; processes: Option[]; classes: FilingClass[]; initialProject: string; initialProcess: string; initialClass: string; maxMb: number;
}) {
  const router = useRouter();
  const [scope, setScope] = React.useState<'project' | 'process' | 'company'>(initialProject ? 'project' : initialProcess ? 'process' : projects.length ? 'project' : 'company');
  const [projectId, setProjectId] = React.useState(initialProject);
  const [processId, setProcessId] = React.useState(initialProcess);
  const [cls, setCls] = React.useState(initialClass);
  const [kind, setKind] = React.useState<'incoming' | 'authored'>('incoming');
  const [title, setTitle] = React.useState('');
  const [party, setParty] = React.useState('');
  const [externalRef, setExternalRef] = React.useState('');
  const [sourceRevision, setSourceRevision] = React.useState('');
  const [files, setFiles] = React.useState<FileList | null>(null);
  const [pending, setPending] = React.useState(false);
  const [error, setError] = React.useState<string | null>(null);
  const stored = React.useRef<{ list: FileList; ids: string[] } | null>(null);
  const commandId = React.useRef(crypto.randomUUID());

  const project = projects.find((p) => p.value === projectId);
  const proposalStage = project ? ['intake', 'pursuit', 'submitted', 'awarded'].includes(project.stage) : false;
  const groups: Array<{ label: string; items: FilingClass[] }> = scope === 'project'
    ? [
        { label: proposalStage ? 'Proposal records' : 'Project records', items: classes.filter((c) => c.scope === (proposalStage ? 'proposal' : 'active')) },
        { label: proposalStage ? 'Project records' : 'Proposal records', items: classes.filter((c) => c.scope === (proposalStage ? 'active' : 'proposal')) },
        { label: 'Company records', items: classes.filter((c) => c.scope === 'company') },
      ]
    : [{ label: 'Company records', items: classes.filter((c) => c.scope === 'company') }];
  const chosen = classes.find((c) => c.code === cls);

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    setError(null);
    if (!files || files.length === 0) { setError('Choose at least one file.'); return; }
    const tooLarge = Array.from(files).find((f) => f.size > maxMb * 1024 * 1024);
    if (tooLarge) { setError(`${tooLarge.name} is larger than ${maxMb} MB.`); return; }
    if (scope === 'project' && !projectId) { setError('Choose the project.'); return; }
    if (scope === 'process' && !processId) { setError('Choose the company process.'); return; }
    setPending(true);
    try {
      if (!stored.current || stored.current.list !== files) {
        const up = await uploadFiles(files);
        if (!up.ok) { setError(up.message); return; }
        stored.current = { list: files, ids: up.ids };
      }
      const r = await runCommand('document.register', {
        title, filing_class: cls, kind, file_ids: stored.current.ids,
        project_id: scope === 'project' ? projectId : null, process_id: scope === 'process' ? processId : null,
        originating_party: party || null, external_ref: externalRef || null, source_revision: sourceRevision || null,
      }, commandId.current);
      if (!r.ok) { if (r.code !== 'unavailable') commandId.current = crypto.randomUUID(); setError(r.message); return; }
      router.push(`/documents/${r.document_id}`);
    } catch {
      setError('The record could not be saved. Check your connection and try again.');
    } finally {
      setPending(false);
    }
  }

  return (
    <form className="lg:max-w-3xl" onSubmit={submit}>
      <FormPanel title="Where does this record belong?">
      <fieldset>
        <legend className="sr-only">Where does this record belong?</legend>
        <div className="flex flex-wrap gap-x-6">
          {([['project', 'A project'], ['process', 'A company process'], ['company', 'Company records']] as const).map(([k, label]) => (
            <label key={k} className="flex min-h-11 items-center gap-2 text-sm">
              <input type="radio" name="scope" checked={scope === k} onChange={() => { setScope(k); setCls(''); }} /> {label}
            </label>
          ))}
        </div>
      </fieldset>
      {scope === 'project' ? (
        <Field id="project" label="Project" required>
          <Select id="project" value={projectId} onChange={(e) => setProjectId(e.target.value)} required>
            <option value="">Choose…</option>
            {projects.map((p) => <option key={p.value} value={p.value}>{p.label}</option>)}
          </Select>
        </Field>
      ) : null}
      {scope === 'process' ? (
        <Field id="process" label="Company process" required>
          <Select id="process" value={processId} onChange={(e) => setProcessId(e.target.value)} required>
            <option value="">Choose…</option>
            {processes.map((p) => <option key={p.value} value={p.value}>{p.label}</option>)}
          </Select>
        </Field>
      ) : null}

      <Field id="cls" label="Filing class" required help={chosen ? `${chosen.contents ?? ''}${chosen.access !== 'TEAM' ? ` Access: ${chosen.access === 'COST' ? 'finance and management only' : 'named people and management only'}.` : ''}` : 'The class decides where the record is filed and who can read it.'}>
        <Select id="cls" value={cls} onChange={(e) => setCls(e.target.value)} required aria-describedby="cls-help">
          <option value="">Choose…</option>
          {groups.filter((g) => g.items.length).map((g) => (
            <optgroup key={g.label} label={g.label}>
              {g.items.map((c) => <option key={c.code} value={c.code}>{c.label}</option>)}
            </optgroup>
          ))}
        </Select>
      </Field>

      </FormPanel>
      <FormPanel title="What is it?">
      <Field id="title" label="Title" required help="Say what it is, not the file name. For example: Pump room layout, level 1.">
        <Input id="title" value={title} onChange={(e) => setTitle(e.target.value)} required maxLength={200} aria-describedby="title-help" />
      </Field>

      <fieldset>
        <legend className="mb-2 text-sm font-semibold">What kind of record is it?</legend>
        <div className="overflow-hidden rounded-sm border border-rule">
          <label className={`flex min-h-11 cursor-pointer items-start gap-3 border-b border-rule px-3 py-3 text-sm ${kind === 'incoming' ? 'bg-brand-soft' : ''}`}>
            <input type="radio" name="kind" className="mt-0.5" checked={kind === 'incoming'} onChange={() => setKind('incoming')} />
            <span><span className="font-semibold">Received or factual record</span><span className="block text-muted">A letter, signed copy, photo, certificate or site record. Registered as received, revision R00.</span></span>
          </label>
          <label className={`flex min-h-11 cursor-pointer items-start gap-3 px-3 py-3 text-sm ${kind === 'authored' ? 'bg-brand-soft' : ''}`}>
            <input type="radio" name="kind" className="mt-0.5" checked={kind === 'authored'} onChange={() => setKind('authored')} />
            <span><span className="font-semibold">Luxurycon work to be checked</span><span className="block text-muted">A drawing, calculation, offer or plan. It stays a draft until you send it for review and it is approved.</span></span>
          </label>
        </div>
      </fieldset>

      <Field id="files" label="Files" required help={`Up to ${maxMb} MB each.`}>
        <Input id="files" type="file" multiple required onChange={(e) => setFiles(e.target.files)} className="py-2" aria-describedby="files-help" />
      </Field>

      {kind === 'incoming' ? (
        <>
          <Field id="party" label="Received from"><Input id="party" value={party} onChange={(e) => setParty(e.target.value)} /></Field>
          <div className="grid gap-5 sm:grid-cols-2">
          <Field id="xref" label="Their reference"><Input id="xref" value={externalRef} onChange={(e) => setExternalRef(e.target.value)} /></Field>
          <Field id="xrev" label="Their revision"><Input id="xrev" value={sourceRevision} onChange={(e) => setSourceRevision(e.target.value)} /></Field>
          </div>
        </>
      ) : null}

      </FormPanel>
      <FormError className="mb-4">{error}</FormError>
      <FormActions><Button type="submit" variant="primary" disabled={pending}>{pending ? 'Uploading…' : 'Register record'}</Button></FormActions>
    </form>
  );
}
