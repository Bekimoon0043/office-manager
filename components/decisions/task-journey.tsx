'use client';

import * as React from 'react';
import { Check, Pause, Undo2 } from 'lucide-react';
import type { HistoryEvent } from '@/lib/types';
import { fmtDate, fmtDateTime } from '@/lib/format';
import { stateLabel } from '@/lib/labels';
import { cn } from '@/lib/utils';

const WAY = ['requested', 'assigned', 'ready', 'active', 'review', 'approved', 'closed'];
// a hold and a correction stand where the work stands
const PLACE: Record<string, string> = { blocked: 'active', correction: 'active' };

/**
 * The way of a task through its real states. A request is shown only when there was one, and dates
 * only when the history has them. Work that ended early has no way to show; its badge says it.
 */
export function TaskJourney({ state, history }: { state: string; history: HistoryEvent[] }) {
  const [seen, setSeen] = React.useState({ state, moved: false });
  if (seen.state !== state) setSeen({ state, moved: true });
  const legs = WAY.filter((k) => k !== 'requested' || state === 'requested' || history.some((e) => e.to === 'requested'));
  const here = legs.indexOf(PLACE[state] ?? state);
  if (here < 0) return null;
  const halted = state in PLACE, finished = state === 'closed';
  const label = (k: string, i: number) => stateLabel('task', i === here ? state : k).label;
  const Mark = state === 'blocked' ? Pause : Undo2;
  return (
    <div className="@container mb-5 print:hidden">
      <p aria-hidden="true" className="flex items-baseline justify-between gap-3 text-sm @2xl:hidden">
        <span className={cn('font-semibold', halted ? 'text-danger' : '')}>{label(legs[here], here)}</span>
        <span className="num text-muted">{legs[here + 1] ? `Next: ${label(legs[here + 1], here + 1)}` : `Step ${here + 1} of ${legs.length}`}</span>
      </p>
      <ol aria-label="Way of this task" className="mt-2 flex gap-1 @2xl:mt-0 @2xl:gap-0">
        {legs.map((k, i) => {
          const at = i <= here ? history.find((e) => e.to === (i === here ? state : k))?.at : undefined;
          const done = i < here || finished;
          return (
            <li key={k} aria-current={i === here ? 'step' : undefined} className="relative min-w-0 flex-1">
              <span aria-hidden="true" className={cn('relative block h-1.5 overflow-hidden rounded-full bg-rule @2xl:absolute @2xl:top-[11px] @2xl:right-1/2 @2xl:h-0.5 @2xl:w-full @2xl:rounded-none', i === 0 && '@2xl:hidden')}>
                <span className={cn('absolute inset-0 origin-left transition-transform duration-700 ease-(--ease-standard)', i <= here ? 'scale-x-100' : 'scale-x-0', done ? 'bg-ok' : halted ? 'bg-danger' : 'bg-gold')} />
              </span>
              <span className="sr-only @2xl:not-sr-only @2xl:relative @2xl:flex @2xl:flex-col @2xl:items-center @2xl:px-1 @2xl:text-center">
                <span aria-hidden="true" className={cn('relative z-1 grid size-6 place-items-center rounded-full border-2 transition-colors duration-500', done ? 'border-ok bg-ok text-on-brand' : i === here ? (halted ? 'border-danger bg-danger text-on-brand' : 'border-gold bg-gold text-on-brand') : 'border-rule bg-ground')}>
                  {done ? <Check className="size-3.5" strokeWidth={3} /> : i === here ? (halted ? <Mark className="size-3.5" strokeWidth={2.5} /> : <span className="size-2 rounded-full bg-on-brand" />) : null}
                  {seen.moved && i === here ? <span key={state} className="pointer-events-none absolute -inset-0.5 rounded-full border-2 border-gold opacity-0 [--ring-to:scale(2.6)] motion-safe:animate-[ring_1100ms_ease-out_500ms]" /> : null}
                </span>
                <span className={cn('mt-2 text-[0.8125rem] leading-tight', i === here ? 'font-semibold' : 'text-muted', i === here && halted ? 'text-danger' : '')}>{label(k, i)}</span>
                <span className="sr-only">{i === here ? ', now' : done ? ', done' : ', not reached yet'}</span>
                {at ? <span className="num mt-0.5 text-xs text-muted" title={fmtDateTime(at)}><span className="sr-only">, </span>{fmtDate(at)}</span> : null}
              </span>
            </li>
          );
        })}
      </ol>
    </div>
  );
}
