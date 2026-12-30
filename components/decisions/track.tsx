import { Check, Hourglass, Lock, Pause, X } from 'lucide-react';
import type { Gate } from '@/lib/types';
import { fmtDateTime } from '@/lib/format';
import { stateLabel } from '@/lib/labels';
import { LiveBadge } from '@/components/ui/display';
import { cn } from '@/lib/utils';

const SIDE: Record<string, string> = { TEC: 'Technical side', FIN: 'Financial side' };

/**
 * Who has to agree and whose turn it is, side by side. Two sides are two different people, so each
 * has its own half. When a refresh brings an answer the line under that half fills. The parts keep
 * their place on the page between refreshes, so plain transitions show the change.
 */
export function DecisionTrack({ gates, open }: { gates: Gate[]; open: boolean }) {
  // the technical side always stands left of the financial side
  const sides = [...gates].sort((a, b) => a.seq - b.seq || Number(b.requirement === 'TEC') - Number(a.requirement === 'TEC') || Number(b.requirement === 'FIN') - Number(a.requirement === 'FIN'));
  return (
    <div className="@container w-full">
      <ol aria-label="Who decides" className={cn('grid gap-2', sides.length > 1 ? '@md:grid-cols-2' : '', sides.length > 2 ? '@2xl:grid-cols-3' : '')}>
        {sides.map((g) => {
          const s = stateLabel('gate', g.state);
          const yours = open && g.can_decide, given = g.state === 'approved', against = g.state === 'returned' || g.state === 'refused';
          const Icon = given ? Check : against ? X : g.state === 'held' ? Pause : g.state === 'waiting' ? Lock : Hourglass;
          return (
            <li key={g.id} aria-current={yours ? 'step' : undefined} className={cn('relative flex items-start gap-3 overflow-hidden rounded-sm bg-paper px-3 pt-3 pb-3.5 ring-1 transition-shadow duration-300', yours ? 'ring-2 ring-gold' : 'ring-rule')}>
              <span aria-hidden="true" className={cn('mt-0.5 grid size-7 shrink-0 place-items-center rounded-full transition-colors duration-500', given ? 'bg-ok-soft text-ok' : against || g.state === 'held' ? 'bg-danger-soft text-danger' : yours ? 'bg-gold-soft text-gold-ink' : 'bg-sunken text-muted')}>
                <Icon key={g.state} className="size-4 motion-safe:animate-[pop_420ms_var(--ease-spring)]" />
              </span>
              <div className="min-w-0 flex-1 text-sm">
                {SIDE[g.requirement] && sides.length > 1 ? <p className="text-xs font-medium text-muted">{SIDE[g.requirement]}</p> : null}
                <p className="leading-snug font-semibold break-words">{g.label ?? g.requirement}</p>
                <p className="mt-1.5 flex flex-wrap items-center gap-x-2 gap-y-1">
                  <LiveBadge tone={yours ? 'gold' : s.tone} label={yours ? 'Your turn' : s.label} />
                  <span className="text-muted">{g.decided_by ? <>{g.decided_by}{g.decided_at ? <span className="num">, {fmtDateTime(g.decided_at)}</span> : null}</> : yours ? null : g.waiting_on ? `With ${g.waiting_on}` : g.state === 'pending' || g.state === 'held' ? 'No eligible approver' : null}</span>
                </p>
              </div>
              <span aria-hidden="true" className="absolute inset-x-0 bottom-0 h-1 bg-sunken">
                <span className={cn('absolute inset-0 origin-left transition-transform duration-700 ease-(--ease-standard)', given || against ? 'scale-x-100' : 'scale-x-0', against ? 'bg-danger' : 'bg-ok')} />
              </span>
            </li>
          );
        })}
      </ol>
    </div>
  );
}
