'use client';

import * as React from 'react';
import { cn } from '@/lib/utils';

/** The frame a table scrolls in. When columns lie outside it, a line above says so and the edge fades. */
export function TableFrame({ label, children }: { label: string; children: React.ReactNode }) {
  const box = React.useRef<HTMLDivElement>(null);
  const [wide, setWide] = React.useState(false);
  const [more, setMore] = React.useState(false);
  const measure = React.useCallback(() => {
    const el = box.current;
    if (!el) return;
    setWide(el.scrollWidth > el.clientWidth + 1);
    setMore(el.scrollLeft + el.clientWidth < el.scrollWidth - 1);
  }, []);
  React.useEffect(() => {
    const el = box.current;
    if (!el) return;
    const watch = new ResizeObserver(measure);
    watch.observe(el);
    if (el.firstElementChild) watch.observe(el.firstElementChild);
    return () => watch.disconnect();
  }, [measure]);
  return (
    <div className="relative">
      {wide ? <p className="border-b border-rule px-4 py-1.5 text-xs text-muted print:hidden">Scroll sideways to see every column</p> : null}
      <div className="relative">
        <div ref={box} role="region" aria-label={label} tabIndex={0} onScroll={measure} className="max-h-[75dvh] overflow-auto focus-visible:-outline-offset-2 print:max-h-none print:overflow-visible">
          {children}
        </div>
        <span aria-hidden="true" className={cn('pointer-events-none absolute inset-y-0 right-0 z-4 w-10 bg-linear-to-l from-paper to-transparent transition-opacity duration-100 print:hidden', more ? 'opacity-100' : 'opacity-0')} />
      </div>
    </div>
  );
}
