'use client';

import * as React from 'react';
import { Button } from '@/components/ui/button';
import { Field, FormError, Input } from '@/components/ui/form';
import { changePassword, type StepState } from './actions';

export function ChangePassword({ email }: { email: string | null }) {
  const [state, action, pending] = React.useActionState<StepState, FormData>(changePassword, null);
  const [shown, setShown] = React.useState(false);
  const type = shown ? 'text' : 'password';
  return (
    <form action={action} className="max-w-sm space-y-4 px-4 py-4">
      <p className="text-sm text-muted">Other phones and computers are signed out when you change it. This one stays signed in.</p>
      {/* tells a password manager which login this belongs to */}
      <input type="text" name="username" autoComplete="username" value={email ?? ''} readOnly hidden />
      <Field id="current" label="Present password" required>
        <Input id="current" name="current" type={type} autoComplete="current-password" required />
      </Field>
      <Field id="password" label="New password" required help="At least 10 characters.">
        <Input id="password" name="password" type={type} autoComplete="new-password" minLength={10} required aria-describedby="password-help" />
      </Field>
      <Field id="again" label="Repeat the new password" required>
        <Input id="again" name="again" type={type} autoComplete="new-password" minLength={10} required />
      </Field>
      <label className="flex min-h-11 items-center gap-3 text-sm"><input type="checkbox" checked={shown} onChange={(e) => setShown(e.target.checked)} />Show the passwords</label>
      <FormError>{state?.error}</FormError>
      {state?.done ? <p role="status" className="text-sm font-semibold text-ok">Your password was changed.</p> : null}
      <Button type="submit" variant="primary" disabled={pending}>{pending ? 'Working…' : 'Change password'}</Button>
    </form>
  );
}
