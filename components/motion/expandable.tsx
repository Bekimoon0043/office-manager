'use client';

import * as React from 'react';
import { ChevronDown } from 'lucide-react';
import { cn } from '@/lib/utils';

/**
 * A row that opens in place. The detail is in the page from the start, so its links work for search
 * and without a second request; while closed it is out of reach of keys and screen readers. onOpen
 * can fetch more the first time. Keep links and buttons out of `summary`; put them in `aside`.
 */
export function Expandable({ summary, aside, children, startOpen = false, emphasis, className, onOpen }: {
  summary: React.ReactNode;
  /** shown beside the summary, outside the button: a link or an action */
  aside?: React.ReactNode;
  children: React.ReactNode; startOpen?: boolean; emphasis?: boolean; className?: string; onOpen?: () => void;
}) {
  const [open, setOpen] = React.useState(startOpen);
  const id = React.useId();
  return (
    <div className={cn('enter-row relative border-b border-rule transition-colors duration-150', open ? 'bg-ground/60' : '', emphasis ? 'before:absolute before:inset-y-3 before:left-0 before:w-[3px] before:rounded-r-full before:bg-gold' : '', className)}>
      <div className="flex items-stretch">
        <button
          type="button" aria-expanded={open} aria-controls={id}
          onClick={() => { if (!open) onOpen?.(); setOpen(!open); }}
          className="group flex min-w-0 flex-1 items-center gap-3 px-4 py-3 text-left sm:px-5 transition-colors duration-100 hover:bg-ground focus-visible:-outline-offset-2 active:scale-100!"
        >
          <span className="min-w-0 flex-1">{summary}</span>
          <ChevronDown aria-hidden="true" className={cn('size-4.5 shrink-0 text-muted transition-transform duration-300 ease-(--ease-spring) group-hover:text-ink', open ? 'rotate-180' : '')} />
        </button>
        {aside ? <div className="flex min-h-11 shrink-0 items-center pr-4 sm:pr-5">{aside}</div> : null}
      </div>
      <div
        id={id} inert={!open}
        className={cn('grid transition-[grid-template-rows,opacity,visibility] ease-(--ease-spring) print:visible print:grid-rows-[1fr] print:opacity-100', open ? 'visible grid-rows-[1fr] opacity-100 duration-350' : 'invisible grid-rows-[0fr] opacity-0 duration-200')}
      >
        <div className="min-h-0 overflow-hidden"><div className="px-4 pt-1 pb-4 sm:px-5">{children}</div></div>
      </div>
    </div>
  );
}
