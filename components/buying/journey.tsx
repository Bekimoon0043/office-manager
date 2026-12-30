import { Check, Pause } from 'lucide-react';
import type { HistoryEvent } from '@/lib/types';
import { fmtDate, fmtDateTime } from '@/lib/format';
import { stateLabel } from '@/lib/labels';
import { cn } from '@/lib/utils';

type Way = {
  /** the states in their order */
  way: string[];
  /** a state that stops the record, and the step it stops at */
  halted?: Record<string, string>;
  /** the last step is reached and nothing follows */
  end?: string[];
};
const WAYS = {
  buy_round: { way: ['draft', 'review', 'open', 'awarded'], halted: { returned: 'draft' }, end: ['awarded'] },
  buy_order: { way: ['review', 'approved', 'placed', 'confirmed', 'closed'], halted: { returned: 'review', held: 'placed' }, end: ['closed'] },
  buy_shipment: { way: ['planned', 'released', 'moving', 'arrived', 'closed'], end: ['closed'] },
  buy_payment: { way: ['review', 'approved', 'reported', 'paid'], halted: { returned: 'review', held: 'approved', unclear: 'reported' }, end: ['paid'] },
  buy_case: { way: ['open', 'review', 'agreed', 'closed'], end: ['closed'] },
  com_contract: { way: ['draft', 'review', 'verified', 'closed'], halted: { returned: 'draft' }, end: ['closed'] },
  com_notice: { way: ['draft', 'review', 'signed', 'served'], halted: { returned: 'draft' }, end: ['served'] },
  com_cert: { way: ['review', 'ready', 'applied', 'checking', 'certified'], halted: { returned: 'review' }, end: ['certified'] },
  stock_issue: { way: ['sent', 'held', 'checking', 'cleared'], end: ['cleared'] },
  stock_transfer: { way: ['requested', 'authorized', 'sent', 'closed'], end: ['closed'] },
  stock_service: { way: ['open', 'away', 'back', 'closed'], end: ['closed'] },
  renewal_case: { way: ['open', 'filed', 'review', 'renewed'], halted: { returned: 'open' }, end: ['renewed'] },
} satisfies Record<string, Way>;

/**
 * The way of a record through its real states, drawn like the way of a task. Dates appear only where
 * the history has them. A record that ended early has no way to show; its badge says it.
 */
export function Journey({ kind, state, history = [] }: { kind: keyof typeof WAYS; state: string; history?: HistoryEvent[] }) {
  const w: Way = WAYS[kind];
  // a step the history shows was passed over is left out
  const place = w.halted?.[state] ?? state, passed = new Set(history.map((e) => e.to)), told = passed.has(state);
  const legs = w.way.filter((k, i) => i === 0 || i >= w.way.indexOf(place) || !told || passed.has(k));
  const here = legs.indexOf(place);
  if (here < 0) return null;
  const halted = Boolean(w.halted?.[state]), finished = Boolean(w.end?.includes(state));
  const label = (k: string, i: number) => stateLabel(kind, i === here ? state : k).label;
  return (
    <div className="@container mb-5 print:hidden">
      <p aria-hidden="true" className="flex items-baseline justify-between gap-3 text-sm @2xl:hidden">
        <span className={cn('font-semibold', halted ? 'text-danger' : '')}>{label(legs[here], here)}</span>
        <span className="num text-right text-muted">{legs[here + 1] ? `Next: ${label(legs[here + 1], here + 1)}` : `Step ${here + 1} of ${legs.length}`}</span>
      </p>
      <ol aria-label="Way of this record" className="mt-2 flex gap-1 @2xl:mt-0 @2xl:gap-0">
        {legs.map((k, i) => {
          const now = i === here, done = i < here || finished;
          const at = i <= here ? history.find((e) => e.to === (now ? state : k))?.at : undefined;
          return (
            <li key={k} aria-current={now ? 'step' : undefined} className="relative min-w-0 flex-1">
              <span aria-hidden="true" className={cn('relative block h-1.5 overflow-hidden rounded-full bg-rule @2xl:absolute @2xl:top-[11px] @2xl:right-1/2 @2xl:h-0.5 @2xl:w-full @2xl:rounded-none', i === 0 && '@2xl:hidden')}>
                <span className={cn('absolute inset-0 origin-left transition-transform duration-700 ease-(--ease-standard)', i <= here ? 'scale-x-100' : 'scale-x-0', done ? 'bg-ok' : halted ? 'bg-danger' : 'bg-gold')} />
              </span>
              <span className="sr-only @2xl:not-sr-only @2xl:relative @2xl:flex @2xl:flex-col @2xl:items-center @2xl:px-1 @2xl:text-center">
                <span aria-hidden="true" className={cn('relative z-1 grid size-6 place-items-center rounded-full border-2 transition-colors duration-500', done ? 'border-ok bg-ok text-on-brand' : now ? (halted ? 'border-danger bg-danger text-on-brand' : 'border-gold bg-gold text-on-brand') : 'border-rule bg-paper')}>
                  {done ? <Check className="size-3.5" strokeWidth={3} /> : now ? (halted ? <Pause className="size-3.5" strokeWidth={2.5} /> : <span className="size-2 rounded-full bg-on-brand" />) : null}
                </span>
                <span className={cn('mt-2 text-[0.8125rem] leading-tight', now ? 'font-semibold' : 'text-muted', now && halted ? 'text-danger' : '')}>{label(k, i)}</span>
                <span className="sr-only">{now ? ', now' : done ? ', done' : ', not reached yet'}</span>
                {at ? <span className="num mt-0.5 text-xs text-muted" title={fmtDateTime(at)}><span className="sr-only">, </span>{fmtDate(at)}</span> : null}
              </span>
            </li>
          );
        })}
      </ol>
    </div>
  );
}
