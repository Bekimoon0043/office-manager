import { cn } from '@/lib/utils';

/** The shield from the company logo. Decorative: the company name always stands beside it. */
export function Emblem({ className }: { className?: string }) {
  // eslint-disable-next-line @next/next/no-img-element -- a small static picture, already sized
  return <img src="/brand/emblem.webp" alt="" width={420} height={399} className={cn('h-auto w-9 shrink-0 select-none', className)} />;
}

/** The shield as a solid piece that turns with the surface around it (see Tilt). `thick` gives it an edge. */
export function Coin({ className, thick }: { className?: string; thick?: boolean }) {
  return (
    <span aria-hidden="true" className={cn('coin block', className)}>
      {thick ? Array.from({ length: 7 }, (_, i) => (
        // eslint-disable-next-line @next/next/no-img-element -- the same small picture, one layer further back
        <img key={i} src="/brand/emblem.webp" alt="" width={420} height={399} className="absolute inset-0 h-auto w-full brightness-[.42] select-none print:hidden" style={{ transform: `translateZ(${(i - 7) * 2.5}px)` }} />
      )) : null}
      <Emblem className="relative w-full" />
    </span>
  );
}

export function Wordmark({ className }: { className?: string }) {
  return <span className={cn('font-brand text-[0.9375rem] font-semibold leading-none tracking-[0.08em] whitespace-nowrap text-chrome-gold', className)}>LUXURY CON</span>;
}
