'use client';

import { useLinkStatus } from 'next/link';
import { cn } from '@/lib/utils';

/** Inside a link: shows that the tap registered while the next page loads on a slow connection. The line grows once, slower and slower, and never repeats. */
export function LinkPending({ className }: { className?: string }) {
  const { pending } = useLinkStatus();
  return (
    <span
      aria-hidden="true"
      className={cn('pointer-events-none absolute inset-x-0 bottom-0 h-0.5 origin-left bg-gold', pending ? 'scale-x-90 opacity-100 [transition:scale_8s_cubic-bezier(.05,.7,.1,1)_120ms,opacity_100ms_120ms]' : 'scale-x-0 opacity-0', className)}
    />
  );
}
