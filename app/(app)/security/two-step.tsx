'use client';

import * as React from 'react';
import { useRouter } from 'next/navigation';
import { Button } from '@/components/ui/button';
import { Field, FormError, Input } from '@/components/ui/form';
import { confirmTwoStep, removeTwoStep, startTwoStep, type EnrolStart, type StepState } from './actions';

export function TwoStep({ on }: { on: boolean }) {
  const router = useRouter();
  const [setup, setSetup] = React.useState<EnrolStart | null>(null);
  const [asking, setAsking] = React.useState(false);
  const [problem, setProblem] = React.useState<string | null>(null);
  const [busy, start] = React.useTransition();
  const [state, confirm, confirming] = React.useActionState<StepState, FormData>(confirmTwoStep, null);

  React.useEffect(() => { if (state?.done) router.refresh(); }, [state, router]);

  if (on) {
    return (
      <div className="px-4 py-4">
        <p>Two-step sign-in is <span className="font-semibold">on</span>. Each sign-in asks for your password and a code from your authenticator app.</p>
        <FormError className="mt-3">{problem}</FormError>
        <div className="mt-4 flex flex-wrap gap-2">
          {asking ? (
            <>
              <Button variant="danger" disabled={busy} onClick={() => start(async () => { const r = await removeTwoStep(); setProblem(r?.error ?? null); setAsking(false); setSetup(null); router.refresh(); })}>{busy ? 'Working…' : 'Turn it off'}</Button>
              <Button variant="secondary" onClick={() => setAsking(false)}>Keep it on</Button>
              <p className="w-full text-sm text-muted">Turn it off only to move to a new phone, then set it up again at once.</p>
            </>
          ) : <Button variant="secondary" onClick={() => setAsking(true)}>Move to a new phone</Button>}
        </div>
      </div>
    );
  }
  if (!setup?.ok) {
    return (
      <div className="px-4 py-4">
        <p>Two-step sign-in is <span className="font-semibold">off</span>. Your password alone opens your account and your decisions.</p>
        <p className="mt-2 text-sm text-muted">You need an authenticator app on your phone, for example Google Authenticator, Microsoft Authenticator or the one in your password manager.</p>
        {setup && !setup.ok ? <FormError className="mt-3">{setup.message}</FormError> : null}
        <Button variant="primary" className="mt-4" disabled={busy} onClick={() => start(async () => setSetup(await startTwoStep()))}>{busy ? 'Working…' : 'Set up two-step sign-in'}</Button>
      </div>
    );
  }
  return (
    <form action={confirm} className="grid gap-6 px-4 py-4 sm:grid-cols-[auto_minmax(0,1fr)]">
      {/* eslint-disable-next-line @next/next/no-img-element -- a data URI made for this session */}
      <img src={setup.qr} alt="QR code for the authenticator app" width={200} height={200} className="rounded-lg border border-rule bg-white p-2" />
      <div className="max-w-sm space-y-4">
        <ol className="list-decimal space-y-1 pl-5 text-sm">
          <li>Open the authenticator app and scan the code.</li>
          <li>Enter the 6 digits it shows.</li>
        </ol>
        <p className="text-sm text-muted">Cannot scan? Enter this key by hand: <span className="num font-semibold break-all text-ink">{setup.secret}</span></p>
        <input type="hidden" name="factor" value={setup.factorId} />
        <Field id="code" label="Code from the app" required>
          <Input id="code" name="code" inputMode="numeric" autoComplete="one-time-code" maxLength={7} required autoFocus />
        </Field>
        <FormError>{state?.error}</FormError>
        <Button type="submit" variant="primary" disabled={confirming}>{confirming ? 'Working…' : 'Turn on'}</Button>
      </div>
    </form>
  );
}
