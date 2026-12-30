'use client';

import * as React from 'react';
import { Check, Minus, X } from 'lucide-react';
import { fmtDate } from '@/lib/format';
import { cn } from '@/lib/utils';
import type { Leg } from '@/components/projects/stages';

const SAID = { done: 'done', current: 'current stage', next: 'not reached yet', skipped: 'passed over', ended: 'ended here' } as const;

/**
 * The way of a project, drawn once for every width: a labelled track where there is room, a bar with
 * the present and the next stage on phones. When a refresh brings another stage the line runs on to
 * it and one ring of light marks the arrival.
 */
export function Journey({ legs }: { legs: Leg[] }) {
  const here = legs.findIndex((l) => l.state === 'current' || l.state === 'ended');
  const now = legs[here];
  const [seen, setSeen] = React.useState({ key: now?.key, moved: false });
  if (seen.key !== now?.key) setSeen({ key: now?.key, moved: true });
  const next = legs[here + 1];
  return (
    <div className="@container">
      <p aria-hidden="true" className="flex items-baseline justify-between gap-3 text-sm @3xl:hidden">
        <span className="font-semibold">{now?.label}</span>
        <span className="text-muted">{next ? <>Next: {next.label}</> : now?.on ? <span className="num">{fmtDate(now.on)}</span> : null}</span>
      </p>
      <ol aria-label="Stages of this project" className="mt-2 flex gap-1 @3xl:mt-0 @3xl:gap-0">
        {legs.map((l, i) => {
          const reached = i <= here;
          return (
            <li key={l.key} aria-current={i === here ? 'step' : undefined} className="relative min-w-0 flex-1">
              <span aria-hidden="true" className={cn('relative block h-1.5 overflow-hidden rounded-full bg-rule @3xl:absolute @3xl:top-[11px] @3xl:right-1/2 @3xl:h-0.5 @3xl:w-full @3xl:rounded-none', i === 0 && '@3xl:hidden')}>
                <span className={cn('absolute inset-0 origin-left transition-transform duration-700 ease-(--ease-standard)', reached ? 'bar-in scale-x-100' : 'scale-x-0', i === here ? (l.state === 'ended' ? 'bg-danger' : 'bg-gold') : l.state === 'skipped' ? 'bg-muted/60' : 'bg-ok')} style={{ animationDelay: `${120 + i * 60}ms` }} />
              </span>
              <span className="sr-only @3xl:not-sr-only @3xl:relative @3xl:z-10 @3xl:flex @3xl:flex-col @3xl:items-center @3xl:px-1 @3xl:text-center">
                <span aria-hidden="true" className={cn(
                  'relative grid size-6 place-items-center rounded-full border-2 transition-colors duration-500',
                  i === here ? (l.state === 'ended' ? 'border-danger bg-danger text-on-brand' : 'border-gold bg-gold text-on-brand')
                    : l.state === 'done' ? 'border-ok bg-ok text-on-brand' : l.state === 'skipped' ? 'border-muted bg-ground text-muted' : 'border-rule bg-ground',
                )}>
                  {l.state === 'done' ? <Check className="size-3.5" strokeWidth={3} /> : l.state === 'skipped' ? <Minus className="size-3.5" /> : l.state === 'ended' ? <X className="size-3.5" strokeWidth={3} /> : l.state === 'current' ? <span className="size-2 rounded-full bg-on-brand" /> : null}
                  {seen.moved && i === here ? <span className="pointer-events-none absolute -inset-0.5 rounded-full border-2 border-gold opacity-0 [--ring-to:scale(2.6)] motion-safe:animate-[ring_1100ms_ease-out_500ms]" /> : null}
                </span>
                <span className={cn('mt-2 text-[0.8125rem] leading-tight', i === here ? 'font-semibold text-ink' : 'text-muted')}>{l.label}</span>
                <span className="sr-only">, {SAID[l.state]}</span>
                {l.on ? <span className="num mt-0.5 text-xs text-muted"><span className="sr-only">, since </span>{fmtDate(l.on)}</span> : null}
              </span>
            </li>
          );
        })}
      </ol>
    </div>
  );
}
