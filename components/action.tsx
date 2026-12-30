'use client';

import * as React from 'react';
import { useRouter } from 'next/navigation';
import { TriangleAlert } from 'lucide-react';
import { runCommand, type CommandResult } from '@/lib/actions';
import { browserClient } from '@/lib/supabase/client';
import { fromLocalInput } from '@/lib/format';
import { Button, type ButtonProps } from '@/components/ui/button';
import { Field, FormError, Input, Select, Textarea } from '@/components/ui/form';
import { Modal, ModalClose, MODAL_BODY } from '@/components/ui/modal';
import { useDirectory } from '@/components/directory';

export type Option = { value: string; label: string };

export type FieldSpec = {
  name: string;
  label: string;
  type?: 'text' | 'textarea' | 'date' | 'datetime' | 'number' | 'select' | 'person' | 'division' | 'checkbox' | 'evidence' | 'files' | 'multiselect' | 'lines' | 'rows';
  required?: boolean;
  help?: string;
  options?: Option[];
  /** evidence: [{ value: "<document_id>|<revision_id>", label }] */
  defaultValue?: string | boolean | string[];
  /** put the value under payload[into][name] instead of payload[name] */
  into?: string;
  /** show only when another field has this value */
  showIf?: { field: string; equals: string | boolean };
  /** number only: multiply the entered value (0.01 turns a percentage into a fraction) */
  scale?: number;
  /** used by the form only, never sent with the command */
  local?: boolean;
  /**
   * files only: register each uploaded file as a received record (document.register) and add it
   * to payload[target] as { document_id, revision_id } evidence
   */
  register?: {
    target: string; classField?: string; project_id?: string | null; process_id?: string | null; titlePrefix?: string;
    /** file every upload under this class instead of asking */
    fixedClass?: string;
    /** send the first registered record as payload[target] = document_id (one file expected) */
    single?: boolean;
  };
  /** rows: the columns of a repeated entry, sent as a list of objects */
  columns?: Array<{ name: string; label: string; options?: Option[]; optional?: boolean; type?: 'date' | 'datetime' | 'number' }>;
  defaultRows?: Array<Record<string, string>>;
  /** multiselect and lines: send each value as { [wrap]: value } */
  wrap?: string;
  /** multiselect and lines: append the values to payload[appendTo] instead of setting payload[name] */
  appendTo?: string;
  /** restrict a person list */
  excludePersonIds?: string[];
  placeholder?: string;
};

type EntryRow = Record<string, string>;
type Values = Record<string, string | boolean | string[] | EntryRow[] | FileList | null>;

export type Starter = { name: string; values: Record<string, string | boolean | string[] | Array<Record<string, string>>> };

export type ActionProps = {
  label: string;
  operation: string;
  /** fixed part of the payload (ids, expected_version) */
  base?: Record<string, unknown>;
  fields?: FieldSpec[];
  title?: string;
  description?: string;
  submitLabel?: string;
  /** ask before running a command that has no fields */
  confirm?: string;
  variant?: ButtonProps['variant'];
  size?: ButtonProps['size'];
  /** go here after success; "{key}" is replaced by result[key] */
  redirectTo?: string;
  disabledReason?: string | null;
  /** ready wording a person may start from; the words in [brackets] must be replaced before sending */
  starters?: Starter[];
  className?: string;
};

export function newId() {
  return crypto.randomUUID();
}

function buildPayload(base: Record<string, unknown>, fields: FieldSpec[], values: Values): Record<string, unknown> {
  const payload: Record<string, unknown> = { ...base };
  for (const f of fields) {
    if (f.type === 'files' || f.local) continue;
    if (f.showIf && values[f.showIf.field] !== f.showIf.equals) continue;
    const raw = values[f.name];
    let v: unknown;
    switch (f.type) {
      case 'checkbox': v = raw === true; break;
      case 'number': v = raw === '' || raw == null ? undefined : Math.round(Number(raw) * (f.scale ?? 1) * 1e6) / 1e6; break;
      case 'datetime': v = raw ? fromLocalInput(String(raw)) : undefined; break;
      case 'evidence':
        v = ((Array.isArray(raw) ? raw : []) as string[]).map((x) => {
          const [document_id, revision_id] = x.split('|');
          return { document_id, revision_id };
        });
        break;
      case 'multiselect': v = Array.isArray(raw) ? raw : []; break;
      case 'rows': v = ((raw as EntryRow[]) ?? []).filter((r) => Object.values(r).some((x) => x.trim())).map((r) => Object.fromEntries(Object.entries(r).filter(([, x]) => x.trim()).map(([k, x]) => [k, f.columns?.find((c) => c.name === k)?.type === 'datetime' ? fromLocalInput(x) : x]))); break;
      case 'lines': v = String(raw ?? '').split('\n').map((s) => s.trim()).filter(Boolean); break;
      default: v = raw === '' || raw == null ? undefined : String(raw).trim();
    }
    if (v === undefined) continue;
    if (Array.isArray(v) && f.wrap) v = (v as string[]).map((x) => ({ [f.wrap as string]: x }));
    if (Array.isArray(v) && f.appendTo) { payload[f.appendTo] = [...((payload[f.appendTo] as unknown[]) ?? []), ...v]; continue; }
    if (f.into) payload[f.into] = { ...((payload[f.into] as Record<string, unknown>) ?? {}), [f.name]: v };
    else payload[f.name] = v;
  }
  return payload;
}

/** The fingerprint of the contents. It finds an identical file whatever its name is. */
async function fingerprint(file: File): Promise<string | undefined> {
  try {
    const hash = await crypto.subtle.digest('SHA-256', await file.arrayBuffer());
    return [...new Uint8Array(hash)].map((b) => b.toString(16).padStart(2, '0')).join('');
  } catch { return undefined; }
}

export async function uploadFiles(files: FileList): Promise<{ ok: true; ids: string[] } | { ok: false; message: string }> {
  const supabase = await browserClient().catch(() => null);
  if (!supabase) return { ok: false, message: 'The upload could not start. Check your connection and try again.' };
  const ids: string[] = [];
  for (const file of Array.from(files)) {
    const begun = await runCommand('document.begin_upload', { filename: file.name, size_bytes: file.size, mime_type: file.type || 'application/octet-stream', sha256: await fingerprint(file) }, newId());
    if (!begun.ok) return { ok: false, message: `${file.name}: ${begun.message}` };
    const { error } = await supabase.storage.from(String(begun.bucket)).upload(String(begun.path), file, {
      upsert: false, contentType: file.type || 'application/octet-stream',
    });
    if (error) return { ok: false, message: `${file.name} could not be uploaded. Check your connection and try again.` };
    ids.push(String(begun.file_id));
  }
  return { ok: true, ids };
}

/** What the button says: its name, that it is working, and a drawn tick once the act is recorded. */
function Progress({ pending, done, label }: { pending: boolean; done: boolean; label: string }) {
  if (!pending) return label;
  if (!done) return 'Working…';
  return (
    <span role="status" className="inline-flex items-center gap-2">
      <svg viewBox="0 0 16 16" fill="none" stroke="currentColor" strokeWidth={2} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
        <path d="M3 8.500L6.500 12L13 4.500" pathLength={1} strokeDasharray={1} className="motion-safe:animate-[draw_260ms_var(--ease-standard)_backwards]" />
      </svg>
      Done
    </span>
  );
}

export function Action(props: ActionProps) {
  const { label, operation, base = {}, fields = [], variant = 'secondary', size, confirm, disabledReason } = props;
  const router = useRouter();
  const directory = useDirectory();
  const formId = React.useId();
  const [open, setOpen] = React.useState(false);
  const [running, setRunning] = React.useState(false);
  const [refreshing, startRefresh] = React.useTransition();
  // the act is recorded; shown on the button while the page fetches the result
  const [done, setDone] = React.useState(false);
  // busy until the page shows the result, so a slow connection never looks like nothing happened
  const pending = running || refreshing || done;
  const [error, setError] = React.useState<string | null>(null);
  const [similar, setSimilar] = React.useState<Array<Record<string, string>> | null>(null);
  const [warning, setWarning] = React.useState<string | null>(null);
  const [undone, setUndone] = React.useState(false);
  const attempt = React.useRef<{ id: string; body: string; retry: boolean }>({ id: '', body: '', retry: false });
  // files already stored for this dialog, so a corrected resubmission does not upload them twice
  const stored = React.useRef(new Map<string, { list: FileList; ids: string[]; evidence?: Array<{ document_id: string; revision_id: string }> }>());
  const initial = React.useMemo(() => {
    const v: Values = {};
    for (const f of fields) v[f.name] = f.type === 'rows' ? (f.defaultRows?.length ? f.defaultRows : [{}]) : f.defaultValue ?? (f.type === 'checkbox' ? false : f.type === 'evidence' || f.type === 'multiselect' ? [] : '');
    return v;
  }, [fields]);
  const [values, setValues] = React.useState<Values>(initial);
  const [starter, setStarter] = React.useState('');
  const set = (name: string, v: Values[string]) => setValues((s) => ({ ...s, [name]: v }));

  const needsDialog = fields.length > 0 || Boolean(confirm);

  async function execute(extra: Record<string, unknown> = {}) {
    const blank = starter ? /\[[^\]"]{2,}\]/.exec(Object.values(values).flatMap((v) => (typeof v === 'string' ? [v] : Array.isArray(v) ? v.flatMap((x) => (typeof x === 'string' ? [x] : Object.values(x))) : [])).join('\n')) : null;
    if (blank) { setError(`Replace the words in brackets first: ${blank[0]}`); return; }
    setRunning(true);
    setError(null);
    try {
      const payload = { ...buildPayload(base, fields, values), ...extra };
      for (const f of fields.filter((x) => x.type === 'files')) {
        const list = values[f.name] as FileList | null;
        if (f.required && (!list || list.length === 0)) {
          setError(`${f.label} is required.`);
          return;
        }
        if (list && list.length) {
          let done = stored.current.get(f.name);
          if (!done || done.list !== list) {
            const up = await uploadFiles(list);
            if (!up.ok) { setError(up.message); return; }
            done = { list, ids: up.ids };
            stored.current.set(f.name, done);
          }
          if (f.register) {
            if (!done.evidence) {
              const cls = f.register.fixedClass ?? String(values[f.register.classField ?? ''] ?? '');
              if (!cls) { setError('Choose the filing class for the uploaded evidence.'); return; }
              const evidence: Array<{ document_id: string; revision_id: string }> = [];
              for (let i = 0; i < done.ids.length; i++) {
                const reg = await runCommand('document.register', {
                  title: `${f.register.titlePrefix ?? ''}${list[i].name}`.slice(0, 200), filing_class: cls, kind: 'incoming',
                  project_id: f.register.project_id ?? null, process_id: f.register.process_id ?? null, file_ids: [done.ids[i]],
                }, newId());
                if (!reg.ok) { setError(`${list[i].name}: ${reg.message}`); return; }
                evidence.push({ document_id: String(reg.document_id), revision_id: String(reg.revision_id) });
              }
              done.evidence = evidence;
            }
            if (f.register.single) payload[f.register.target] = done.evidence[0]?.document_id;
            else payload[f.register.target] = [...((payload[f.register.target] as unknown[]) ?? []), ...done.evidence];
          } else {
            payload[f.name] = done.ids;
          }
        }
      }
      const body = JSON.stringify(payload);
      // a retry of the same request after a lost connection reuses its id, so it cannot act twice
      if (!(attempt.current.retry && attempt.current.body === body)) attempt.current = { id: newId(), body, retry: false };
      const result: CommandResult = await runCommand(operation, payload, attempt.current.id);
      if (!result.ok) {
        attempt.current.retry = result.code === 'unavailable';
        setError(result.message);
        return;
      }
      attempt.current = { id: '', body: '', retry: false };
      if (result.status === 'similar_found' && Array.isArray(result.similar)) {
        setSimilar(result.similar as Array<Record<string, string>>);
        return;
      }
      setDone(true);
      const warn = (result.workload_warning ?? result.warning) as string | null | undefined;
      if (props.redirectTo) {
        const to = props.redirectTo.replace(/\{(\w+)\}/g, (_, k) => String(result[k] ?? ''));
        startRefresh(() => { router.push(to); setDone(false); });
        return;
      }
      if (warn && needsDialog) { router.refresh(); setDone(false); setUndone(result.not_done === true); setWarning(String(warn)); return; }
      startRefresh(() => {
        router.refresh();
        // a dialog keeps its tick, and stays shut to a second press, until it has gone
        if (!needsDialog) setDone(false);
        setOpen(false);
        setValues(initial);
        setSimilar(null);
      });
      stored.current.clear();
    } catch {
      attempt.current.retry = true;
      setError('The action could not be completed. Check your connection and try again.');
    } finally {
      setRunning(false);
    }
  }

  if (disabledReason) {
    return (
      <span className="inline-flex flex-col">
        <Button variant={variant} size={size} disabled aria-describedby={`${formId}-why`} className={props.className}>{label}</Button>
        <span id={`${formId}-why`} className="mt-1 max-w-56 text-xs text-muted">{disabledReason}</span>
      </span>
    );
  }

  if (!needsDialog) {
    return (
      <span className="inline-flex flex-col">
        <Button variant={variant} size={size} disabled={pending} onClick={() => execute()} className={props.className}>
          <Progress pending={pending} done={done} label={label} />
        </Button>
        {error ? <span role="alert" className="mt-1 max-w-64 text-sm font-semibold text-danger">{error}</span> : null}
      </span>
    );
  }

  return (
    <Modal
      open={open} onOpenChange={(o) => { setOpen(o); if (o) setDone(false); if (!o) { setError(null); setSimilar(null); setWarning(null); } }}
      trigger={<Button variant={variant} size={size} className={props.className}>{label}</Button>}
      title={props.title ?? label} describedBy={props.description || confirm ? `${formId}-desc` : undefined}
    >
          {warning ? (
            <div className={MODAL_BODY}>
              <p role="status" className="flex gap-2.5 rounded-sm border border-warn/40 bg-warn-soft px-3 py-2.5 text-sm"><TriangleAlert className="mt-px size-4.5 shrink-0 text-warn" aria-hidden="true" /><span>{undone ? null : <><strong>Saved.</strong>{' '}</>}{warning}</span></p>
              <Button variant="primary" onClick={() => { setOpen(false); setWarning(null); setValues(initial); }}>Close</Button>
            </div>
          ) : similar ? (
            <div className={MODAL_BODY}>
              <p className="text-sm">Similar open work already exists. Check it before sending a new request.</p>
              <ul className="border-t border-rule">
                {similar.map((s, i) => (
                  <li key={i} className="border-b border-rule py-2 text-sm">
                    <span className="num text-muted">{s.ref}</span> {s.title}
                    {s.owner ? <span className="text-muted"> · {s.owner}</span> : null}
                  </li>
                ))}
              </ul>
              <FormError>{error}</FormError>
              <div className="flex flex-wrap gap-2">
                <Button variant="primary" disabled={pending} onClick={() => execute({ confirm_not_duplicate: true })}>
                  <Progress pending={pending} done={done} label="This is different work. Send it" />
                </Button>
                <ModalClose asChild><Button variant="secondary">Cancel</Button></ModalClose>
              </div>
            </div>
          ) : (
            <form
              id={formId}
              className={MODAL_BODY}
              onSubmit={(e) => { e.preventDefault(); void execute(); }}
            >
              {props.description || confirm ? <p id={`${formId}-desc`} className="text-sm text-muted">{props.description ?? confirm}</p> : null}
              {props.starters?.length ? (
                <Field id={`${formId}-starter`} label="Start from a template" help="Fills in wording you can change. Replace the words in [brackets].">
                  <Select id={`${formId}-starter`} value={starter} onChange={(e) => { const t = props.starters?.[Number(e.target.value)]; setStarter(e.target.value); setError(null); if (e.target.value !== '' && t) setValues((v) => ({ ...v, ...t.values })); }}>
                    <option value="">No template</option>
                    {props.starters.map((t, i) => <option key={t.name} value={i}>{t.name}</option>)}
                  </Select>
                </Field>
              ) : null}
              {fields.map((f) => {
                if (f.showIf && values[f.showIf.field] !== f.showIf.equals) return null;
                const id = `${formId}-${f.name}`;
                const common = { id, name: f.name, required: f.required, 'aria-describedby': f.help ? `${id}-help` : undefined };
                const value = values[f.name];
                if (f.type === 'checkbox') {
                  return (
                    <label key={f.name} htmlFor={id} className="flex min-h-11 items-start gap-3 text-sm">
                      <input id={id} type="checkbox" className="mt-0.5 shrink-0" checked={value === true} onChange={(e) => set(f.name, e.target.checked)} />
                      <span><span className="font-semibold">{f.label}</span>{f.help ? <span className="block text-muted">{f.help}</span> : null}</span>
                    </label>
                  );
                }
                if (f.type === 'evidence' || f.type === 'multiselect') {
                  const selected = (Array.isArray(value) ? value : []) as string[];
                  return (
                    <fieldset key={f.name} className="min-w-0">
                      <legend className="mb-1 text-sm font-semibold">{f.label}{f.required ? <span className="font-normal text-muted"> (required)</span> : null}</legend>
                      {f.help ? <p className="mb-1 text-sm text-muted">{f.help}</p> : null}
                      {(f.options ?? []).length === 0 ? (
                        <p className="rounded-sm border border-rule bg-sunken px-3 py-2 text-sm text-muted">
                          {f.type === 'evidence' ? 'No registered documents are available here yet. Register the evidence under Documents first.' : 'Nothing to choose from.'}
                        </p>
                      ) : (
                        <div className="max-h-56 overflow-y-auto rounded-sm border border-control bg-paper">
                          {(f.options ?? []).map((o) => (
                            <label key={o.value} className="flex min-h-11 items-center gap-3 border-b border-rule px-3 text-sm last:border-b-0 hover:bg-sunken has-checked:bg-brand-soft">
                              <input
                                type="checkbox"
                                className="shrink-0"
                                checked={selected.includes(o.value)}
                                onChange={(e) => set(f.name, e.target.checked ? [...selected, o.value] : selected.filter((x) => x !== o.value))}
                              />
                              <span className="min-w-0 break-words">{o.label}</span>
                            </label>
                          ))}
                        </div>
                      )}
                    </fieldset>
                  );
                }
                if (f.type === 'rows') {
                  const rows = (value as EntryRow[]) ?? [];
                  const put = (i: number, k: string, x: string) => set(f.name, rows.map((r, j) => (j === i ? { ...r, [k]: x } : r)));
                  return (
                    <fieldset key={f.name} className="min-w-0">
                      <legend className="mb-1 text-sm font-semibold">{f.label}{f.required ? <span className="font-normal text-muted"> (required)</span> : null}</legend>
                      {f.help ? <p className="mb-1 text-sm text-muted">{f.help}</p> : null}
                      {rows.map((r, i) => (
                        <div key={i} className="mb-2 space-y-3 rounded-sm border border-rule bg-paper px-3 py-3">
                          {(f.columns ?? []).map((c) => (
                            <Field key={c.name} id={`${id}-${i}-${c.name}`} label={c.label} required={!c.optional}>
                              {c.options ? (
                                <Select id={`${id}-${i}-${c.name}`} value={r[c.name] ?? ''} onChange={(e) => put(i, c.name, e.target.value)}>
                                  <option value="">Choose…</option>
                                  {c.options.map((o) => <option key={o.value} value={o.value}>{o.label}</option>)}
                                </Select>
                              ) : <Input type={c.type === 'datetime' ? 'datetime-local' : c.type ?? 'text'} step={c.type === 'number' ? 'any' : undefined} id={`${id}-${i}-${c.name}`} value={r[c.name] ?? ''} onChange={(e) => put(i, c.name, e.target.value)} />}
                            </Field>
                          ))}
                          {rows.length > 1 ? <Button type="button" size="sm" variant="quiet" onClick={() => set(f.name, rows.filter((_, j) => j !== i))}>Remove line {i + 1}</Button> : null}
                        </div>
                      ))}
                      <Button type="button" size="sm" variant="secondary" onClick={() => set(f.name, [...rows, {}])}>Add a line</Button>
                    </fieldset>
                  );
                }
                let control: React.ReactNode;
                if (f.type === 'textarea' || f.type === 'lines') {
                  control = <Textarea {...common} value={String(value ?? '')} placeholder={f.placeholder} onChange={(e) => set(f.name, e.target.value)} />;
                } else if (f.type === 'select' || f.type === 'person' || f.type === 'division') {
                  const options: Option[] = f.type === 'person'
                    ? directory.people.filter((p) => !f.excludePersonIds?.includes(p.id)).map((p) => ({ value: p.id, label: p.job_title ? `${p.name} · ${p.job_title}` : p.name }))
                    : f.type === 'division' ? directory.divisions.map((d) => ({ value: d.id, label: d.name })) : (f.options ?? []);
                  control = (
                    <Select {...common} value={String(value ?? '')} onChange={(e) => set(f.name, e.target.value)}>
                      <option value="">{f.required ? 'Choose…' : 'None'}</option>
                      {options.map((o) => <option key={o.value} value={o.value}>{o.label}</option>)}
                    </Select>
                  );
                } else if (f.type === 'files') {
                  control = <Input {...common} type="file" multiple onChange={(e) => set(f.name, e.target.files)} className="py-2" />;
                } else {
                  control = (
                    <Input
                      {...common}
                      type={f.type === 'datetime' ? 'datetime-local' : f.type === 'date' ? 'date' : f.type === 'number' ? 'number' : 'text'}
                      step={f.type === 'number' ? 'any' : undefined}
                      inputMode={f.type === 'number' ? 'decimal' : undefined}
                      value={String(value ?? '')}
                      placeholder={f.placeholder}
                      onChange={(e) => set(f.name, e.target.value)}
                    />
                  );
                }
                return <Field key={f.name} id={id} label={f.label} required={f.required} help={f.help}>{control}</Field>;
              })}
              <div className="sticky bottom-0 -mx-4 -mb-5 border-t border-rule bg-raised px-4 pt-3 pb-[max(1rem,env(safe-area-inset-bottom))] sm:-mx-6 sm:px-6">
                <FormError className="mb-3">{error}</FormError>
                <div className="flex flex-wrap gap-2">
                <Button type="submit" variant={variant === 'danger' ? 'danger' : 'primary'} disabled={pending}>
                  <Progress pending={pending} done={done} label={props.submitLabel ?? label} />
                </Button>
                <ModalClose asChild><Button variant="secondary">Cancel</Button></ModalClose>
                </div>
              </div>
            </form>
          )}
    </Modal>
  );
}
