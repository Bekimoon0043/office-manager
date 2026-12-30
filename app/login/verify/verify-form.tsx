'use client';

import * as React from 'react';
import { verifyCode, type LoginState } from '@/app/login/actions';
import { Button } from '@/components/ui/button';
import { Field, FormError, Input } from '@/components/ui/form';

export function VerifyForm({ next }: { next: string }) {
  const [state, action, pending] = React.useActionState<LoginState, FormData>(verifyCode, null);
  return (
    <form action={action} className="mt-5 space-y-4">
      <input type="hidden" name="next" value={next} />
      <Field id="code" label="Code" required>
        <Input id="code" name="code" inputMode="numeric" autoComplete="one-time-code" maxLength={7} required autoFocus />
      </Field>
      <FormError>{state?.error}</FormError>
      <Button type="submit" variant="primary" size="block" disabled={pending}>{pending ? 'Working…' : 'Continue'}</Button>
    </form>
  );
}
