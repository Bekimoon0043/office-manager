'use client';

import * as React from 'react';
import { useRouter } from 'next/navigation';
import { runCommand } from '@/lib/actions';
import { Button } from '@/components/ui/button';
import { Field, FormError, Input, Select, Textarea } from '@/components/ui/form';
import { MODAL_BODY, Modal, ModalClose } from '@/components/ui/modal';

/** Proposes a new value for one policy setting. The other manager confirms it (action A11). */
export function PolicyChange({ settingKey, value, title, note, choices }: { settingKey: string; value: unknown; title: string; note: string; choices: Array<{ value: string; label: string }> }) {
  const router = useRouter();
  const descId = React.useId();
  const kind = typeof value === 'number' ? 'number' : typeof value === 'boolean' ? 'boolean' : typeof value === 'string' ? (choices.length > 1 ? 'choice' : 'string') : Array.isArray(value) && value.every((x) => typeof x === 'string') ? 'lines' : value && typeof value === 'object' && (Object.keys(value).length ? Object.entries(value).every(([k, x]) => /^[A-Z]{3}$/.test(k) && typeof x === 'number') : settingKey === 'buying.fin_ceiling') ? 'amounts' : 'json';
  const [open, setOpen] = React.useState(false);
  const [text, setText] = React.useState(kind === 'json' ? JSON.stringify(value, null, 2) : kind === 'lines' ? (value as string[]).join('\n') : kind === 'amounts' ? Object.entries(value as object).map(([k, v]) => `${k} ${v}`).join('\n') : String(value));
  const [flag, setFlag] = React.useState(value === true);
  const [reason, setReason] = React.useState('');
  const [pending, setPending] = React.useState(false);
  const [error, setError] = React.useState<string | null>(null);

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    setError(null);
    let next: unknown;
    if (kind === 'number') { next = Number(text); if (!Number.isFinite(next as number)) { setError('Enter a number.'); return; } }
    else if (kind === 'boolean') next = flag;
    else if (kind === 'string' || kind === 'choice') next = text.trim();
    else if (kind === 'lines') next = text.split('\n').map((x) => x.trim()).filter(Boolean);
    else if (kind === 'amounts') {
      // strict on purpose: 500.000 must never be read as 500
      const rows = text.split('\n').map((x) => x.trim()).filter(Boolean).map((x) => /^([A-Za-z]{3})\s+(\d{1,3}(?:,\d{3})+(?:\.\d{1,2})?|\d+(?:\.\d{1,2})?)$/.exec(x)).map((m) => m && ([m[1].toUpperCase(), Number(m[2].replace(/,/g, ''))] as const));
      if (rows.some((x) => !x)) { setError('Write one currency and its amount on each line, for example ETB 500,000 or ETB 500,000.50.'); return; }
      if (new Set(rows.map((x) => x![0])).size !== rows.length) { setError('A currency is written twice. Keep one line for each currency.'); return; }
      next = Object.fromEntries(rows as Array<readonly [string, number]>);
    }
    else { try { next = JSON.parse(text); } catch { setError('The value is not valid JSON.'); return; } }
    setPending(true);
    try {
      const r = await runCommand('policy.propose', { key: settingKey, value: next, reason, status: 'confirmed' }, crypto.randomUUID());
      if (!r.ok) { setError(r.message); return; }
      setOpen(false);
      router.push(`/approvals/${r.request_id}`);
    } catch {
      setError('The proposal was not sent. Check your connection and try again.');
    } finally {
      setPending(false);
    }
  }

  return (
    <Modal open={open} onOpenChange={setOpen} title={`Change: ${title}`} describedBy={descId} trigger={<Button size="sm" variant="secondary">Propose change</Button>}>
          <form className={MODAL_BODY} onSubmit={submit}>
            <p id={descId} className="text-sm text-muted">{note ? `${note} ` : ''}The change applies when the other manager confirms it. The earlier value is kept in the history.</p>
            {kind === 'boolean' ? (
              <label className="flex min-h-11 items-center gap-3 text-sm"><input type="checkbox" checked={flag} onChange={(e) => setFlag(e.target.checked)} /> <span className="font-semibold">Switched on</span></label>
            ) : kind === 'choice' ? (
              <Field id="pv" label="New value" required><Select id="pv" value={text} onChange={(e) => setText(e.target.value)} required>{choices.map((c) => <option key={c.value} value={c.value}>{c.label}</option>)}</Select></Field>
            ) : kind === 'lines' || kind === 'amounts' ? (
              <Field id="pv" label="New value" help={kind === 'lines' ? 'One on each line.' : 'One currency on each line, for example ETB 500,000. A currency without a line here has no limit set, so its requests are held.'}><Textarea id="pv" rows={5} value={text} onChange={(e) => setText(e.target.value)} /></Field>
            ) : kind === 'json' ? (
              <Field id="pv" label="New value (JSON)" required><Textarea id="pv" rows={6} className="num" value={text} onChange={(e) => setText(e.target.value)} required /></Field>
            ) : (
              <Field id="pv" label="New value" required><Input id="pv" type={kind === 'number' ? 'number' : 'text'} step="any" value={text} onChange={(e) => setText(e.target.value)} required /></Field>
            )}
            <Field id="pr" label="Reason" required><Textarea id="pr" rows={3} value={reason} onChange={(e) => setReason(e.target.value)} required /></Field>
            <FormError>{error}</FormError>
            <div className="flex flex-wrap gap-2">
              <Button type="submit" variant="primary" disabled={pending}>{pending ? 'Working…' : 'Propose'}</Button>
              <ModalClose asChild><Button variant="secondary">Cancel</Button></ModalClose>
            </div>
          </form>
    </Modal>
  );
}
