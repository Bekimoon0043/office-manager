'use client';

import * as React from 'react';
import { cn } from '@/lib/utils';

/** Holds a count and jumps once each time it rises. */
export function Pop({ n, className, children }: { n: number; className?: string; children: React.ReactNode }) {
  const [seen, setSeen] = React.useState({ n, rises: 0 });
  if (seen.n !== n) setSeen({ n, rises: seen.rises + (n > seen.n ? 1 : 0) });
  return <span key={seen.rises} className={cn(className, seen.rises ? 'animate-[pop_420ms_var(--ease-spring)]' : '')}>{children}</span>;
}
