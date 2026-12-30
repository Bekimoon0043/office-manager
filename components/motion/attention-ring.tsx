import { cn } from '@/lib/utils';

/**
 * Three slow bronze rings around one card, then it is still. Bronze says "now", so it is off unless
 * the page asks for it: always for the first item of Home, elsewhere only for work that is overdue
 * or a decision that is the reader's. Once per page. It takes over the space below the card, and the
 * card keeps its place when the matter is no longer the reader's.
 */
export function AttentionRing({ on = false, children, className }: { on?: boolean; children: React.ReactNode; className?: string }) {
  return (
    <div className={cn('relative mb-5 rounded-lg [&>:last-child]:mb-0', className)}>
      {on ? (
        <span
          key="ring" aria-hidden="true"
          className="pointer-events-none absolute inset-0 z-1 rounded-[inherit] border-2 border-gold opacity-0 [--ring-to:scale(1.015,1.07)] motion-safe:animate-[ring_1.5s_ease-out_500ms_3] print:hidden"
        />
      ) : null}
      {children}
    </div>
  );
}
