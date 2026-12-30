'use client';

import * as React from 'react';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { runCommand } from '@/lib/actions';
import { fmtDateTime, fromLocalInput, toLocalInput } from '@/lib/format';
import { CHANNELS, EFFECTS, TAGS } from '@/lib/contracts';
import { uploadFiles, type Option } from '@/components/action';
import { Button } from '@/components/ui/button';
import { Field, FormError, Input, Select, Textarea } from '@/components/ui/form';
import { Notice } from '@/components/ui/display';

type Entry = { id: string; payload: Record<string, unknown> & { title: string; device_at: string }; error?: string };
const queueKey = (me: string) => `lc-events-waiting:${me}`;
const draftKey = (me: string) => `lc-event-draft:${me}`;
const load = (me: string): Entry[] => { try { return JSON.parse(window.localStorage.getItem(queueKey(me)) ?? '[]') as Entry[]; } catch { return []; } };
const store = (me: string, rows: Entry[]) => { window.localStorage.setItem(queueKey(me), JSON.stringify(rows)); window.dispatchEvent(new Event('lc-events-waiting')); };

/** One command id for each entry, so sending twice still records it once. */
async function send(e: Entry): Promise<{ sent: boolean; error?: string }> {
  try {
    const r = await runCommand('event.log', e.payload, e.id);
    if (r.ok) return { sent: true };
    return r.code === 'unavailable' ? { sent: false } : { sent: false, error: r.message };
  } catch { return { sent: false }; }
}

/** Entries written without a connection. They leave this device only after the server confirmed them. */
export function WaitingEvents({ me }: { me: string }) {
  const router = useRouter();
  const [rows, setRows] = React.useState<Entry[]>([]);
  const [busy, setBusy] = React.useState(false);
  const running = React.useRef(false);
  const flush = React.useCallback(async (retryRefused = false) => {
    if (running.current || !navigator.onLine) return;
    running.current = true; setBusy(true);
    let sent = 0;
    for (const e of load(me)) {
      if (e.error && !retryRefused) continue;
      const r = await send(e);
      if (r.sent) { sent += 1; store(me, load(me).filter((x) => x.id !== e.id)); }
      // a refused command keeps nothing on the server, so the next try needs a new id
      else if (r.error) store(me, load(me).map((x) => (x.id === e.id ? { ...x, id: crypto.randomUUID(), error: r.error } : x)));
      else break;
    }
    running.current = false; setBusy(false);
    if (sent) router.refresh();
  }, [me, router]);
  React.useEffect(() => {
    const show = () => setRows(load(me));
    const online = () => void flush();
    show(); void flush();
    window.addEventListener('lc-events-waiting', show); window.addEventListener('storage', show); window.addEventListener('online', online);
    return () => { window.removeEventListener('lc-events-waiting', show); window.removeEventListener('storage', show); window.removeEventListener('online', online); };
  }, [me, flush]);
  if (!rows.length) return null;
  return (
    <section aria-live="polite" className="mb-5 overflow-hidden rounded-lg border border-gold bg-paper">
      <div className="flex flex-wrap items-center justify-between gap-3 border-b border-rule px-4 py-3"><h2 className="font-semibold">Pending synchronization <span className="num font-normal text-muted">{rows.length}</span></h2><Button size="sm" variant="primary" disabled={busy} onClick={() => void flush(true)}>{busy ? 'Sending…' : 'Send now'}</Button></div>
      <p className="border-b border-rule px-4 py-3 text-sm">Kept on this device only. The office cannot see it yet. If it is urgent, call the project owner.</p>
      {rows.map((e) => <div key={e.id} className="flex flex-wrap items-start justify-between gap-3 border-b border-rule px-4 py-3 text-sm"><div><p className="font-semibold">{e.payload.title}</p><p className="num text-muted">Written {fmtDateTime(e.payload.device_at)}</p>{e.error ? <p role="alert" className="font-semibold text-danger">{e.error}</p> : null}</div>
        {e.error ? <div className="flex gap-2"><Button size="sm" onClick={() => { window.localStorage.setItem(draftKey(me), JSON.stringify(e.payload)); store(me, load(me).filter((x) => x.id !== e.id)); router.push('/contracts/new?draft=1'); }}>Correct it</Button></div> : null}</div>)}
    </section>
  );
}

const EMPTY = { project_id: '', title: '', request: '', person: '', organization: '', channel: '', location: '', happened_at: '', observers: '', drawing: '', urgent: '', time_effect: 'unknown', cost_effect: 'unknown', fallback: '' };
type V = typeof EMPTY;

export function EventForm({ me, projects, project }: { me: string; projects: Option[]; project: string }) {
  const router = useRouter();
  const [v, setV] = React.useState<V>({ ...EMPTY, project_id: project });
  const [tags, setTags] = React.useState<string[]>([]);
  const [underWay, setUnderWay] = React.useState(false);
  const [online, setOnline] = React.useState(true);
  const [pending, setPending] = React.useState(false);
  const [error, setError] = React.useState<string | null>(null);
  const [saved, setSaved] = React.useState(false);
  const [ready, setReady] = React.useState(false);
  const files = React.useRef<HTMLInputElement>(null);
  const uploaded = React.useRef<string | null>(null);
  const [lostFile, setLostFile] = React.useState(false);
  const [sent, setSent] = React.useState(false);
  const commandId = React.useRef('');
  const put = (k: keyof V) => (e: React.ChangeEvent<HTMLInputElement | HTMLTextAreaElement | HTMLSelectElement>) => setV((s) => ({ ...s, [k]: e.target.value }));

  React.useEffect(() => {
    commandId.current = crypto.randomUUID();
    try {
      const d = JSON.parse(window.localStorage.getItem(draftKey(me)) ?? 'null') as (Partial<V> & { tags?: string[]; under_way?: boolean }) | null;
      if (d) {
        setV((s) => ({ ...s, ...Object.fromEntries(Object.keys(EMPTY).filter((k) => typeof d[k as keyof V] === 'string').map((k) => [k, d[k as keyof V]])), project_id: project || d.project_id || '', happened_at: /Z$|\+/.test(d.happened_at ?? '') ? toLocalInput(d.happened_at) : d.happened_at ?? '' }));
        setTags(d.tags ?? []); setUnderWay(Boolean(d.under_way));
      }
    } catch { /* an unreadable draft is ignored */ }
    setReady(true);
    const on = () => setOnline(navigator.onLine);
    on(); window.addEventListener('online', on); window.addEventListener('offline', on);
    return () => { window.removeEventListener('online', on); window.removeEventListener('offline', on); };
  }, [me, project]);
  React.useEffect(() => {
    if (!ready || saved) return;
    const t = window.setTimeout(() => { try { if (v.title || v.request || v.person) window.localStorage.setItem(draftKey(me), JSON.stringify({ ...v, tags, under_way: underWay })); } catch { /* storage may be unavailable */ } }, 300);
    return () => window.clearTimeout(t);
  }, [v, tags, underWay, ready, saved, me]);

  // the waiting list above sends the entry; say so here once it has left this device
  React.useEffect(() => {
    if (!saved) return;
    const look = () => setSent(!load(me).some((x) => x.id === commandId.current || x.error));
    window.addEventListener('lc-events-waiting', look);
    return () => window.removeEventListener('lc-events-waiting', look);
  }, [saved, me]);

  const payload = (offline: boolean) => ({
    ...Object.fromEntries(Object.entries(v).filter(([, x]) => x.trim() !== '')), title: v.title.trim(), happened_at: fromLocalInput(v.happened_at), tags, under_way: underWay, device_at: new Date().toISOString(), offline,
    ...(uploaded.current ? { document_id: uploaded.current } : {}),
  });
  function keep() {
    setLostFile(Boolean(files.current?.files?.length) && !uploaded.current);
    try {
      store(me, [...load(me), { id: commandId.current, payload: payload(true) }]);
      window.localStorage.removeItem(draftKey(me));
      setSaved(true);
    } catch { setError('This device could not keep the entry. Write it down and call the project owner.'); }
  }
  async function submit(e: React.FormEvent) {
    e.preventDefault(); setError(null);
    if (!navigator.onLine) { keep(); return; }
    setPending(true);
    try {
      const list = files.current?.files;
      if (list?.length && !uploaded.current) {
        const up = await uploadFiles(list);
        if (!up.ok) { setError(`${up.message} Your text is kept on this device.`); return; }
        const d = await runCommand('document.register', { title: list[0].name.slice(0, 200), filing_class: 'FILE.A07', kind: 'incoming', project_id: v.project_id, file_ids: [up.ids[0]] }, crypto.randomUUID());
        if (!d.ok) { setError(d.message); return; }
        uploaded.current = String(d.document_id);
      }
      const r = await runCommand('event.log', payload(false), commandId.current);
      if (!r.ok) {
        // the connection broke on the way: the same entry waits here and is sent again with the same id
        if (r.code === 'unavailable') { keep(); return; }
        commandId.current = crypto.randomUUID(); setError(r.message); return;
      }
      window.localStorage.removeItem(draftKey(me)); setSaved(true); router.push(`/contracts/events/${r.event_id}`);
    } catch { keep(); } finally { setPending(false); }
  }
  if (saved && sent) return <Notice title="Sent. The project owner can see it now.">{lostFile ? 'Open it and attach the file. ' : ''}<Link className="font-semibold underline" href="/contracts?view=events">Open instructions and delays</Link></Notice>;
  if (saved && !pending) return <Notice tone="warn" title="Saved on this device. Pending synchronization.">It is sent when the connection is back and you open the app. Until then the office cannot see it. {lostFile ? 'The file is not kept: attach it after the entry is sent. ' : ''}<Link className="font-semibold underline" href="/contracts">Open contracts</Link></Notice>;
  const opts = (o: Record<string, string>) => Object.entries(o).map(([k, l]) => <option key={k} value={k}>{l}</option>);
  return (
    <form onSubmit={submit} className="space-y-5 rounded-lg border border-rule bg-paper px-4 py-5 sm:px-6">
      {!online ? <Notice tone="warn" title="No connection">You can still write this down. It stays on this device and is sent later with the time you wrote it. Attach photos after it is sent.</Notice> : null}
      <Field id="project_id" label="Project" required><Select id="project_id" required value={v.project_id} onChange={put('project_id')}><option value="">Choose…</option>{projects.map((p) => <option key={p.value} value={p.value}>{p.label}</option>)}</Select></Field>
      <Field id="title" label="Short name" required><Input id="title" required maxLength={160} value={v.title} onChange={put('title')} /></Field>
      <Field id="request" label="What was asked for, or what happened" required help="Use their own words, in the language they used."><Textarea id="request" required rows={4} value={v.request} onChange={put('request')} aria-describedby="request-help" /></Field>
      <div className="grid gap-4 sm:grid-cols-2">
        <Field id="person" label="Who asked, or who saw it" required><Input id="person" required value={v.person} onChange={put('person')} /></Field>
        <Field id="organization" label="Their company"><Input id="organization" value={v.organization} onChange={put('organization')} /></Field>
        <Field id="channel" label="How" required><Select id="channel" required value={v.channel} onChange={put('channel')}><option value="">Choose…</option>{opts(CHANNELS)}</Select></Field>
        <Field id="location" label="Where exactly" required><Input id="location" required value={v.location} onChange={put('location')} /></Field>
        <Field id="happened_at" label="When" required><Input id="happened_at" type="datetime-local" required value={v.happened_at} onChange={put('happened_at')} /></Field>
        <Field id="observers" label="Who else was there"><Input id="observers" value={v.observers} onChange={put('observers')} /></Field>
        <Field id="time_effect" label="Will it cost time?"><Select id="time_effect" value={v.time_effect} onChange={put('time_effect')}>{opts(EFFECTS)}</Select></Field>
        <Field id="cost_effect" label="Will it cost money?"><Select id="cost_effect" value={v.cost_effect} onChange={put('cost_effect')}>{opts(EFFECTS)}</Select></Field>
      </div>
      <fieldset><legend className="mb-1 text-sm font-semibold">What it is about</legend><div className="flex flex-wrap gap-x-6">{Object.entries(TAGS).map(([k, l]) => <label key={k} className="flex min-h-11 items-center gap-2 text-sm"><input type="checkbox" checked={tags.includes(k)} onChange={(e) => setTags((t) => (e.target.checked ? [...t, k] : t.filter((x) => x !== k)))} />{l}</label>)}</div></fieldset>
      <Field id="urgent" label="Danger or urgent reason" help="Leave it empty if it is not urgent. Management is told at once."><Input id="urgent" value={v.urgent} onChange={put('urgent')} aria-describedby="urgent-help" /></Field>
      {v.urgent && !online ? <Field id="fallback" label="Who did you call, and when?" required><Input id="fallback" required value={v.fallback} onChange={put('fallback')} /></Field> : null}
      <Field id="drawing" label="Drawing number"><Input id="drawing" value={v.drawing} onChange={put('drawing')} /></Field>
      <label className="flex min-h-11 items-center gap-2 text-sm"><input type="checkbox" checked={underWay} onChange={(e) => setUnderWay(e.target.checked)} />The changed work has already started</label>
      {online ? <Field id="file" label="Photo, message or letter"><Input id="file" ref={files} type="file" className="py-2" onChange={() => { uploaded.current = null; }} /></Field> : null}
      <p className="text-sm text-muted">Recording this does not allow the work and does not accept a price. The project owner reviews it.</p>
      <FormError>{error}</FormError>
      <Button type="submit" variant="primary" size="block" disabled={pending || !ready}>{pending ? 'Sending…' : online ? 'Record it' : 'Save on this device'}</Button>
    </form>
  );
}
