'use client';

import * as React from 'react';
import Link from 'next/link';
import { LinkPending } from '@/components/link-pending';
import { Marker } from '@/components/motion/marker';
import { cn } from '@/lib/utils';

export function Tabs({ tabs, current }: { tabs: Array<{ key: string; label: string; href: string; count?: number }>; current: string }) {
  const id = React.useId();
  return (
    <nav aria-label="Views" className="-mx-3 mb-5 flex gap-1 overflow-x-auto overflow-y-hidden border-b border-rule px-3 [scrollbar-width:thin] sm:mx-0 sm:px-0 print:hidden">
      {tabs.map((t) => {
        const on = t.key === current;
        return (
          <Link
            key={t.key} href={t.href} aria-current={on ? 'page' : undefined}
            className={cn('tap group relative flex min-h-12 items-center px-3 text-sm whitespace-nowrap transition-colors duration-150 focus-visible:-outline-offset-2', on ? 'font-semibold text-ink' : 'font-medium text-muted hover:text-ink')}
          >
            {on ? <Marker id={id} className="absolute inset-x-2 bottom-0 h-[3px] rounded-t-full bg-brand" /> : <span aria-hidden="true" className="absolute inset-x-2 bottom-0 h-[3px] origin-center scale-x-0 rounded-t-full bg-rule transition-transform duration-150 group-hover:scale-x-100" />}
            {t.label}
            {t.count !== undefined ? <span className={cn('num ml-2 rounded-full px-1.5 text-xs leading-5 transition-colors duration-150', on ? 'bg-brand-soft text-brand' : 'bg-sunken text-muted')}>{t.count}</span> : null}
            <LinkPending />
          </Link>
        );
      })}
    </nav>
  );
}

/** One row of filters above the lists they scope. The active one can be cleared by choosing "All". */
export function FilterChips({ label, current, options }: { label: string; current: string | null; options: Array<{ key: string | null; label: string; href: string }> }) {
  const id = React.useId();
  return (
    <nav aria-label={label} className="mb-5 flex flex-wrap gap-2 print:hidden">
      {options.map((o) => {
        const on = o.key === current;
        return (
          <Link
            key={o.key ?? 'all'} href={o.href} scroll={false} aria-current={on ? 'true' : undefined}
            className={cn('tap relative inline-flex min-h-11 items-center rounded-full px-4 text-sm transition-[color,background-color,box-shadow,scale] duration-150 active:scale-[.97]', on ? 'font-semibold text-brand' : 'bg-paper font-medium text-ink shadow-card hover:shadow-raised')}
          >
            {on ? <Marker id={id} className="absolute inset-0 rounded-full bg-brand-soft ring-1 ring-brand ring-inset" /> : null}
            <span className="relative">{o.label}</span>
            <LinkPending className="inset-x-4" />
          </Link>
        );
      })}
    </nav>
  );
}
