'use client';

import * as React from 'react';
import { setPassword, type LoginState } from '@/app/login/actions';
import { Button } from '@/components/ui/button';
import { Field, FormError, Input } from '@/components/ui/form';

export function SetPasswordForm() {
  const [state, action, pending] = React.useActionState<LoginState, FormData>(setPassword, null);
  return (
    <form action={action} className="mt-5 space-y-4">
      <Field id="password" label="New password" required help="At least 10 characters.">
        <Input id="password" name="password" type="password" autoComplete="new-password" minLength={10} required aria-describedby="password-help" />
      </Field>
      <Field id="again" label="Repeat the password" required>
        <Input id="again" name="again" type="password" autoComplete="new-password" minLength={10} required />
      </Field>
      <FormError>{state?.error}</FormError>
      <Button type="submit" variant="primary" size="block" disabled={pending}>{pending ? 'Working…' : 'Save password'}</Button>
    </form>
  );
}
