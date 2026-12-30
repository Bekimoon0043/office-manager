'use client';

import * as React from 'react';
import { cn } from '@/lib/utils';

/**
 * A status that shows its own change. As long as the word stays the same this is a plain badge.
 * When a refresh brings another word the old one leaves, the new one arrives and one ring of light
 * marks that the act had an effect.
 */
export function StatusChange({ label, className }: { label: string; className: string }) {
  const [seen, setSeen] = React.useState<{ label: string; className: string; old: { label: string; className: string } | null; n: number }>({ label, className, old: null, n: 0 });
  if (seen.label !== label) setSeen({ label, className, old: { label: seen.label, className: seen.className }, n: seen.n + 1 });
  // the old word is gone from the page once the light has passed
  React.useEffect(() => {
    if (!seen.old) return;
    const t = setTimeout(() => setSeen((s) => ({ ...s, old: null })), 1300);
    return () => clearTimeout(t);
  }, [seen.n, seen.old]);
  const dot = <span aria-hidden="true" className="size-1.5 shrink-0 rounded-full bg-current" />;
  if (!seen.old) return <span className={className}>{dot}{label}</span>;
  return (
    <span key={seen.n} className="relative inline-flex">
      <span aria-hidden="true" className={cn(seen.old.className, 'absolute top-0 left-0 opacity-0 motion-safe:animate-[status-out_260ms_ease-in] print:hidden')}>{dot}{seen.old.label}</span>
      <span className={cn(className, 'animate-[status-in_380ms_var(--ease-spring)_180ms_backwards]')}>{dot}{label}</span>
      <span aria-hidden="true" className="pointer-events-none absolute inset-0 rounded-full border-2 border-gold opacity-0 [--ring-to:scale(1.25,1.9)] motion-safe:animate-[ring_800ms_ease-out_380ms] print:hidden" />
    </span>
  );
}
