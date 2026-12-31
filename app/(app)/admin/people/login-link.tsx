'use client';

import * as React from 'react';
import { useRouter } from 'next/navigation';
import { Button } from '@/components/ui/button';
import { FormError, Field, Input } from '@/components/ui/form';
import { Modal, MODAL_BODY } from '@/components/ui/modal';
import type { LoginLinkResult } from '@/lib/core/logins';
import { changeEmailFor, issueLoginLink, removeTwoStepFor } from './actions';

export function LoginLink({ personId, hasLogin }: { personId: string; hasLogin: boolean }) {
  const router = useRouter();
  const [pending, setPending] = React.useState(false);
  const [result, setResult] = React.useState<LoginLinkResult | null>(null);
  const [copied, setCopied] = React.useState(false);

  async function issue() {
    setPending(true); setCopied(false);
    try { setResult(await issueLoginLink(personId)); router.refresh(); }
    catch { setResult({ ok: false, message: 'The link could not be issued. Check your connection and try again.' }); }
    finally { setPending(false); }
  }

  return (
    <span className="inline-flex max-w-full flex-col gap-1">
      <Button size="sm" variant="secondary" disabled={pending} onClick={issue}>{pending ? 'Working…' : hasLogin ? 'Password reset link' : 'Create login'}</Button>
      {result && !result.ok ? <span role="alert" className="text-sm font-semibold text-danger">{result.message}</span> : null}
      {result?.ok ? (
        <span role="status" className="block rounded-lg border border-gold/50 bg-gold-soft px-4 py-3 text-sm">
          <span className="block font-semibold">One-time link for {result.name}</span>
          <span className="block text-muted">Give it to them directly. It signs them in once and asks them to choose a password. Sign-in name: {result.email}</span>
          <input readOnly value={result.link} aria-label="One-time sign-in link" className="num mt-2 block w-full rounded-sm border border-control bg-paper px-3 py-1 text-xs" onFocus={(e) => e.currentTarget.select()} />
          <Button size="sm" variant="quiet" onClick={async () => { try { await navigator.clipboard.writeText(result.link); setCopied(true); } catch { setCopied(false); } }}>{copied ? 'Copied' : 'Copy link'}</Button>
        </span>
      ) : null}
    </span>
  );
}

export function ChangeEmail({ personId, name, email }: { personId: string; name: string; email: string | null }) {
  const router = useRouter();
  const [open, setOpen] = React.useState(false);
  const [value, setValue] = React.useState(email ?? '');
  const [result, setResult] = React.useState<{ ok: boolean; message: string } | null>(null);
  const [busy, start] = React.useTransition();
  const id = React.useId();
  return (
    <Modal
      open={open} onOpenChange={(o) => { setOpen(o); if (o) { setValue(email ?? ''); setResult(null); } }} title={`Sign-in email of ${name}`} describedBy={`${id}-desc`}
      trigger={<Button size="sm" variant="quiet">Change sign-in email</Button>}
    >
      <form
        className={MODAL_BODY}
        onSubmit={(e) => { e.preventDefault(); start(async () => {
          try { const r = await changeEmailFor(personId, value.trim()); setResult(r); if (r.ok) router.refresh(); }
          catch { setResult({ ok: false, message: 'It could not be changed. Check your connection and try again.' }); }
        }); }}
      >
        <p id={`${id}-desc`} className="text-sm text-muted">They sign in with the new address from now on. The password stays the same. They and every manager are told.</p>
        <Field id={id} label="New sign-in email" required><Input id={id} type="email" autoComplete="off" required value={value} onChange={(e) => setValue(e.target.value)} /></Field>
        <FormError>{result && !result.ok ? result.message : null}</FormError>
        {result?.ok ? <p role="status" className="text-sm font-semibold text-ok">{result.message}</p> : null}
        <div className="flex flex-wrap gap-2">
          {result?.ok ? <Button type="button" variant="primary" onClick={() => setOpen(false)}>Close</Button>
            : <><Button type="submit" variant="primary" disabled={busy || value.trim() === (email ?? '')}>{busy ? 'Working…' : 'Change email'}</Button><Button type="button" variant="secondary" onClick={() => setOpen(false)}>Cancel</Button></>}
        </div>
      </form>
    </Modal>
  );
}

export function RemoveTwoStep({ personId, name }: { personId: string; name: string }) {
  const [asking, setAsking] = React.useState(false);
  const [message, setMessage] = React.useState<{ ok: boolean; message: string } | null>(null);
  const [busy, start] = React.useTransition();
  if (!asking) {
    return (
      <span className="inline-flex max-w-full flex-col gap-1">
        <Button size="sm" variant="quiet" onClick={() => { setMessage(null); setAsking(true); }}>Lost phone</Button>
        {message ? <span role="status" className={`text-sm font-semibold ${message.ok ? 'text-ok' : 'text-danger'}`}>{message.message}</span> : null}
      </span>
    );
  }
  return (
    <span className="block w-full rounded-lg border border-gold/50 bg-gold-soft px-4 py-3 text-sm">
      <span className="block font-semibold">Remove two-step sign-in for {name}?</span>
      <span className="block text-muted">Confirm in person that they lost the phone. Every manager is told.</span>
      <span className="mt-2 flex gap-2">
        <Button size="sm" variant="danger" disabled={busy} onClick={() => start(async () => {
          try { setMessage(await removeTwoStepFor(personId)); } catch { setMessage({ ok: false, message: 'It could not be removed. Try again.' }); }
          setAsking(false);
        })}>{busy ? 'Working…' : 'Remove'}</Button>
        <Button size="sm" variant="secondary" onClick={() => setAsking(false)}>Cancel</Button>
      </span>
    </span>
  );
}
