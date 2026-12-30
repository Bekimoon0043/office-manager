'use client';

import * as React from 'react';
import { useRouter } from 'next/navigation';
import { runCommand } from '@/lib/actions';
import type { ReadField } from '@/lib/assist';
import { fmtDateTime } from '@/lib/format';
import { Button } from '@/components/ui/button';
import { Badge, Notice, StateBadge } from '@/components/ui/display';
import { FormError, Input, Label, Textarea } from '@/components/ui/form';

type Entry = { value: string; reason: string; unreadable: boolean };
type Clash = { label: string; theirs: string | null; by: string | null; at: string | null; yours: string | null };

const start = (f: ReadField): Entry => ({ value: f.final ?? f.proposed ?? '', reason: '', unreadable: f.state === 'unreadable' });

/**
 * One detail at a time. A proposed value counts only after its own confirmation, so there is no
 * button for all of them. What was typed stays on this device until it is saved, and a value that
 * somebody else saved first is shown beside it instead of being replaced.
 */
export function ReadingForm({ jobId, fields, canEdit, onPage }: { jobId: string; fields: ReadField[]; canEdit: boolean; onPage?: (page: number) => void }) {
  const router = useRouter();
  const store = `reading:${jobId}`;
  const [draft, setDraft] = React.useState<Record<string, Entry>>({});
  const [busy, setBusy] = React.useState<string | null>(null);
  const [errors, setErrors] = React.useState<Record<string, string>>({});
  const [clash, setClash] = React.useState<Record<string, Clash>>({});
  const attempts = React.useRef<Map<string, { body: string; id: string }>>(new Map());
  const [, refresh] = React.useTransition();

  React.useEffect(() => { try { const s = sessionStorage.getItem(store); if (s) setDraft(JSON.parse(s) as Record<string, Entry>); } catch { /* no draft */ } }, [store]);
  const keep = (next: Record<string, Entry>) => { setDraft(next); try { if (Object.keys(next).length) sessionStorage.setItem(store, JSON.stringify(next)); else sessionStorage.removeItem(store); } catch { /* storage is full or closed */ } };
  const entry = (f: ReadField) => draft[f.id] ?? start(f);
  const set = (f: ReadField, o: Partial<Entry>) => keep({ ...draft, [f.id]: { ...entry(f), ...o } });

  async function save(list: ReadField[], key: string) {
    setBusy(key); setErrors((e) => Object.fromEntries(Object.entries(e).filter(([k]) => k !== key)));
    const payload = { job_id: jobId, fields: list.map((f) => { const e = entry(f); return { id: f.id, version: f.version, ...(e.unreadable ? { unreadable: true } : { value: e.value.trim() }), ...(e.reason.trim() ? { reason: e.reason.trim() } : {}) }; }) };
    const body = JSON.stringify(payload), old = attempts.current.get(key), id = old?.body === body ? old.id : crypto.randomUUID();
    attempts.current.set(key, { body, id });
    try {
      const r = await runCommand('assist.field', payload, id);
      if (!r.ok) { setErrors((e) => ({ ...e, [key]: r.message })); return; }
      attempts.current.delete(key);
      const other = (r.conflicts ?? []) as Array<Clash & { field_id: number | string }>;
      const lost = new Set(other.map((c) => String(c.field_id)));
      setClash((c) => ({ ...Object.fromEntries(Object.entries(c).filter(([k]) => !list.some((f) => String(f.id) === k))), ...Object.fromEntries(other.map((c2) => [String(c2.field_id), c2])) }));
      keep(Object.fromEntries(Object.entries(draft).filter(([k]) => lost.has(k) || !list.some((f) => String(f.id) === k))));
      refresh(() => router.refresh());
    } catch { setErrors((e) => ({ ...e, [key]: 'There is no connection. What you typed is kept on this device.' })); } finally { setBusy(null); }
  }

  const typed = fields.filter((f) => f.state === 'open' && !f.proposed && !f.doubt && draft[f.id] && (draft[f.id].unreadable ? draft[f.id].reason.trim() : draft[f.id].value.trim()));
  const rows = [...new Set(fields.map((f) => f.row))].sort((a, b) => a - b);
  return (
    <div>
      {rows.map((row) => (
        <div key={row} >
          {row > 0 ? <p className="border-b border-rule bg-sunken px-4 py-2 text-sm font-semibold">Line <span className="num">{row}</span></p> : null}
          {fields.filter((f) => f.row === row).map((f) => {
            const id = `f${f.id}`, e = entry(f), dirty = Boolean(draft[f.id]), c = clash[f.id];
            const editable = canEdit, changed = e.unreadable || (f.proposed ? e.value.trim() !== f.proposed : false) || f.state !== 'open';
            const reason = editable && (dirty || f.state === 'open') && (Boolean(f.doubt) || (changed && dirty));
            const long = f.kind === 'text' && (e.value.length > 60 || ['instruction', 'quote', 'decisions', 'required_response', 'scope'].includes(f.key));
            return (
              <div key={f.id} className="border-b border-rule px-4 py-3">
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <Label htmlFor={id} required={f.required} className="mb-0">{f.label}</Label>
                  {f.state !== 'open' ? <StateBadge kind="ai_field" state={f.state} /> : f.proposed || f.doubt ? <Badge tone="warn">To check</Badge> : null}
                </div>
                {f.original ? <p className="mt-1 text-sm"><span className="text-muted">Printed: </span><q className="break-words">{f.original}</q>{f.page ? onPage ? <button type="button" className="tap ml-2 font-semibold text-brand underline-offset-4 hover:underline" onClick={() => onPage(f.page as number)}>Page <span className="num">{f.page}</span></button> : <span className="num text-muted"> page {f.page}</span> : null}</p> : null}
                {f.doubt && f.state === 'open' ? <p className="mt-1 text-sm font-semibold text-warn">{f.doubt}</p> : null}
                {!editable ? <p className="mt-1 break-words">{f.state === 'unreadable' ? 'Cannot be read' : f.final ?? f.proposed ?? <span className="text-muted">Not filled in</span>}</p> : <>
                  {e.unreadable ? null : long
                    ? <Textarea id={id} className="mt-1" value={e.value} onChange={(x) => set(f, { value: x.target.value })} />
                    : <Input id={id} className="mt-1" type={f.kind === 'date' ? 'date' : 'text'} inputMode={f.kind === 'number' ? 'decimal' : undefined} value={e.value} onChange={(x) => set(f, { value: x.target.value })} />}
                  <label className="mt-1 flex min-h-11 w-fit items-center gap-2 text-sm"><input type="checkbox" className="size-5 accent-brand" checked={e.unreadable} onChange={(x) => set(f, { unreadable: x.target.checked })} />Cannot be read</label>
                  {reason ? <div className="mt-1"><Label htmlFor={`${id}r`} required>{f.doubt ? 'How you checked it' : 'Why it differs'}</Label><Input id={`${id}r`} value={e.reason} onChange={(x) => set(f, { reason: x.target.value })} /></div> : null}
                  {c ? <div className="mt-3 [&>*]:mb-0"><Notice tone="danger" title="Somebody saved this detail before you."><p>{c.by}: <strong>{c.theirs ?? 'cannot be read'}</strong>{c.at ? <span className="num text-muted"> {fmtDateTime(c.at)}</span> : null}</p><p>Yours: <strong>{c.yours ?? 'cannot be read'}</strong></p>
                    <Button className="mt-2" variant="secondary" size="sm" onClick={() => { setClash((x) => Object.fromEntries(Object.entries(x).filter(([k]) => k !== String(f.id)))); keep(Object.fromEntries(Object.entries(draft).filter(([k]) => k !== String(f.id)))); }}>Keep their value</Button></Notice></div> : null}
                  {errors[f.id] ? <p role="alert" className="mt-1 text-sm font-semibold text-danger">{errors[f.id]}</p> : null}
                  {f.proposed || f.doubt || c || (f.state !== 'open' && dirty) ? <Button className="mt-2" size="sm" variant={f.state === 'open' && !changed ? 'primary' : 'secondary'} disabled={busy !== null || (!e.unreadable && !e.value.trim()) || (f.state !== 'open' && !dirty)} onClick={() => save([f], String(f.id))}>{busy === String(f.id) ? 'Saving' : c ? 'Save mine instead' : f.state === 'open' && !f.proposed ? 'Save' : f.state === 'open' && !changed ? 'Accept' : 'Save the correction'}</Button> : null}
                </>}
                {f.by ? <p className="mt-1 text-xs text-muted">{f.by}{f.at ? <span className="num"> {fmtDateTime(f.at)}</span> : null}</p> : null}
              </div>
            );
          })}
        </div>
      ))}
      {canEdit && fields.some((f) => f.state === 'open' && !f.proposed && !f.doubt) ? <div className="px-4 py-3">
        <FormError className="mb-3">{errors.typed}</FormError>
        <Button disabled={busy !== null || typed.length === 0} onClick={() => save(typed, 'typed')}>{busy === 'typed' ? 'Saving' : typed.length ? `Save what I typed (${typed.length})` : 'Save what I typed'}</Button>
      </div> : null}
    </div>
  );
}
