import Link from 'next/link';
import { LinkPending } from '@/components/link-pending';
import { Marker } from '@/components/motion/marker';
import { SettledList } from '@/components/motion/settled-list';
import { Badge } from '@/components/ui/display';
import { fmtDateTime, fmtRelative } from '@/lib/format';
import { cn } from '@/lib/utils';

export type QueueItem = {
  /** where it is decided, for screens without the desk */
  href: string; id: string; ref: string; title: string; mine: boolean; held: boolean; overdue: boolean; due: string | null; opened: string | null;
  requester: string | null; steps: string[]; holders: string[];
};

function Body({ q }: { q: QueueItem }) {
  return (
    <>
      <span className="relative flex items-baseline justify-between gap-3 text-xs text-muted">
        <span className="num">{q.ref}</span>
        {q.due ? <span className={cn('num', q.overdue ? 'font-semibold text-danger' : '')} title={fmtDateTime(q.due)}>{q.overdue ? 'was due' : 'due'} {fmtRelative(q.due)}</span> : null}
      </span>
      <span className="relative mt-0.5 line-clamp-2 leading-snug font-semibold break-words">{q.title}</span>
      <span className="relative mt-1 flex flex-wrap items-center gap-x-2 gap-y-1 text-[0.8125rem] text-muted">
        {q.held ? <Badge tone="danger">Held</Badge> : q.overdue ? <Badge tone="danger">Past review target</Badge> : null}
        <span className="font-medium text-ink">{q.steps.join(', ')}</span>
        {q.mine ? (q.requester ? <span>asked by {q.requester}</span> : null) : <span>with {q.holders.join(', ') || 'no eligible approver'}</span>}
      </span>
    </>
  );
}

/** Requests in line. On wide screens a row fills the desk beside it, on small ones it opens the record. */
export function Queue({ items, current, at }: { items: QueueItem[]; current: string | null; at: (id: string) => string }) {
  const row = 'tap relative block px-4 py-3 text-sm transition-colors duration-100 focus-visible:-outline-offset-2 active:bg-sunken';
  return (
    <SettledList>
      {items.map((q) => {
        const on = q.id === current;
        return (
          <div key={q.id} className="relative border-b border-rule">
            <Link href={at(q.id)} aria-current={on ? 'true' : undefined} className={cn(row, 'max-lg:hidden', on ? '' : 'hover:bg-ground')}>
              {on ? <Marker id="desk-row" className="absolute inset-x-1.5 inset-y-1 rounded-sm bg-brand-soft shadow-[inset_3px_0_0_var(--gold)]" /> : null}
              <Body q={q} /><LinkPending />
            </Link>
            <Link href={q.href} className={cn(row, 'hover:bg-ground lg:hidden', q.mine ? 'before:absolute before:inset-y-3 before:left-0 before:w-[3px] before:rounded-r-full before:bg-gold' : '')}><Body q={q} /><LinkPending /></Link>
          </div>
        );
      })}
    </SettledList>
  );
}
