'use client';

import * as React from 'react';
import { requestReset, signIn, type LoginState } from './actions';
import { Button } from '@/components/ui/button';
import { Field, FormError, Input } from '@/components/ui/form';

export function LoginForm({ next, linkError }: { next: string; linkError: boolean }) {
  const [mode, setMode] = React.useState<'signin' | 'reset'>('signin');
  const [state, action, pending] = React.useActionState<LoginState, FormData>(mode === 'signin' ? signIn : requestReset, null);
  return (
    <form action={action} className="mt-5 space-y-4">
      <input type="hidden" name="next" value={next} />
      {linkError ? <FormError>That link is no longer valid. Sign in, or ask management for a new link.</FormError> : null}
      <Field id="email" label="Email address" required>
        <Input id="email" name="email" type="email" autoComplete="username" required />
      </Field>
      {mode === 'signin' ? (
        <Field id="password" label="Password" required>
          <Input id="password" name="password" type="password" autoComplete="current-password" required />
        </Field>
      ) : null}
      <FormError>{state?.error}</FormError>
      {state?.notice ? <p role="status" className="rounded-sm border border-ok/40 bg-ok-soft px-3 py-2.5 text-sm">{state.notice}</p> : null}
      <Button type="submit" variant="primary" size="block" disabled={pending}>
        {pending ? 'Working…' : mode === 'signin' ? 'Sign in' : 'Send reset link'}
      </Button>
      <Button variant="quiet" className="px-0" onClick={() => setMode(mode === 'signin' ? 'reset' : 'signin')}>
        {mode === 'signin' ? 'Forgot password' : 'Back to sign in'}
      </Button>
    </form>
  );
}
