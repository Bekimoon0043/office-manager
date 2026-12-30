import { CircleAlert, CircleCheck, CircleDashed } from 'lucide-react';
import { fmtNumber } from '@/lib/format';
import { fieldLabel } from '@/lib/forms/guide';
import type { CheckResult } from '@/lib/forms/checks';
import { cn } from '@/lib/utils';

/** What the numbers and dates of a form say about themselves. The words carry the result, the colour only repeats it. */
export function CheckPanel({ check, className, showMissing = true }: { check: CheckResult; className?: string; showMissing?: boolean }) {
  const { problems, results } = check, missing = showMissing ? check.missing : [];
  if (!problems.length && !results.length && !missing.length && !showMissing) return null;
  const state = problems.length ? 'bad' : missing.length ? 'open' : 'good';
  const Icon = { bad: CircleAlert, open: CircleDashed, good: CircleCheck }[state];
  return (
    <div role="status" className={cn('rounded-lg border px-4 py-3.5 text-sm', { bad: 'border-danger/40 bg-danger-soft', open: 'border-rule bg-ground', good: 'border-ok/40 bg-ok-soft' }[state], className)}>
      <p className={cn('flex items-center gap-2 font-semibold', { bad: 'text-danger', open: 'text-ink', good: 'text-ok' }[state])}>
        <Icon className="size-4.5 shrink-0" aria-hidden="true" />
        {state === 'bad' ? `${problems.length === 1 ? 'One thing does' : `${problems.length} things do`} not fit together` : state === 'open' ? `${missing.length} ${missing.length === 1 ? 'answer is' : 'answers are'} still needed` : 'The entry fits together'}
      </p>
      {problems.length ? <ul className="mt-2 space-y-1 pl-6.5">{problems.map((p) => <li key={p} className="list-disc marker:text-danger">{p}</li>)}</ul> : null}
      {missing.length ? <p className="mt-1.5 pl-6.5 text-muted">{missing.map(fieldLabel).join(', ')}</p> : null}
      {results.length ? (
        <dl className="mt-3 flex flex-wrap gap-2 pl-6.5">
          {results.map((r) => <div key={r.label} className="rounded-md bg-paper px-3 py-2 shadow-card"><dt className="text-xs text-muted">{r.label}</dt><dd className="num text-lg leading-tight font-semibold">{fmtNumber(r.value, 6)}</dd></div>)}
        </dl>
      ) : null}
    </div>
  );
}
