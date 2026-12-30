'use client';

import * as React from 'react';
import { useRouter } from 'next/navigation';
import { Button } from '@/components/ui/button';
import { issueLoginLink, removeTwoStepFor, type LoginLinkResult } from './actions';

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
