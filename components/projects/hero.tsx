import Link from 'next/link';
import { ArrowLeft } from 'lucide-react';
import { fmtNumber } from '@/lib/format';
import { cn } from '@/lib/utils';
import { CountUp } from '@/components/motion/count-up';
import { AttentionRing } from '@/components/motion/attention-ring';
import { Building } from '@/components/graphs/skyline';
import { LinkPending } from '@/components/link-pending';

/** The lit green head of a record. On phones `actions` do not show here: the page sets them below the next step, so that step stays in the first view. `under` leaves room for the card that overlaps its lower edge. */
export function Hero({ back, kicker, title, state, meta, figure, actions, children, under, className }: {
  back?: { href: string; label: string }; kicker?: React.ReactNode; title: React.ReactNode; state?: React.ReactNode; meta?: React.ReactNode;
  figure?: React.ReactNode; actions?: React.ReactNode; children?: React.ReactNode; under?: boolean; className?: string;
}) {
  return (
    <header className={cn('on-chrome relative rounded-xl px-4 pt-3 shadow-raised sm:px-7 sm:pt-5', under ? 'pb-14 sm:pb-16 print:pb-5' : 'mb-5 pb-5 sm:pb-7', className)}>
      {back || actions ? <div className="flex flex-wrap items-center justify-between gap-x-4 gap-y-1 print:hidden">
        {back ? <Link href={back.href} className="tap relative inline-flex min-h-11 items-center gap-1.5 text-sm font-medium text-muted hover:text-ink">
          <ArrowLeft className="size-4" aria-hidden="true" />{back.label}<LinkPending />
        </Link> : <span />}
        {actions ? <div className="hidden sm:block">{actions}</div> : null}
      </div> : null}
      <div className={cn('mt-1 grid gap-x-10 gap-y-4 sm:mt-2', figure ? 'lg:grid-cols-[minmax(0,1fr)_minmax(20rem,27rem)]' : '')}>
        <div className="min-w-0">
          {kicker ? <p className="num text-[0.8125rem] font-medium text-gold">{kicker}</p> : null}
          <h1 className="mt-1 max-w-3xl text-[1.625rem] leading-[1.15] break-words sm:text-[2rem] lg:text-[2.375rem]">{title}</h1>
          {meta ? <p className="mt-1.5 flex flex-wrap gap-x-4 text-sm text-muted sm:text-base">{meta}</p> : null}
          {state ? <div className="mt-3 flex flex-wrap items-center gap-2 empty:hidden">{state}</div> : null}
        </div>
        {figure}
      </div>
      {children ? <div className="mt-5 sm:mt-8">{children}</div> : null}
    </header>
  );
}

/** Accepted against planned progress as the largest figure of the page. The bar repeats the figures. */
export function HeroProgress({ accepted, planned, label, reason }: { accepted: number | null; planned: number | null; label: string; reason?: string }) {
  if (accepted === null) return (
    <div className="lg:text-right"><p className="text-sm text-muted">{label}</p><p className="mt-1 text-lg font-semibold">Not available</p>{reason ? <p className="mt-1 text-sm text-warn">{reason}</p> : null}</div>
  );
  const a = Math.round(accepted * 10) / 10, gap = planned === null ? null : Math.round((planned - accepted) * 10) / 10;
  const at = (v: number) => `${Math.max(0, Math.min(100, v))}%`;
  return (
    <div className="grid items-center gap-x-5 sm:grid-cols-[7rem_1fr]">
      <Building t={{ done: a, plan: planned }} className="max-sm:hidden print:hidden" />
      <div>
      <p className="text-sm text-muted">{label}</p>
      <div className="flex flex-wrap items-end justify-between gap-x-4">
        <p className="num text-[2.75rem] leading-none font-semibold tracking-[-0.04em] sm:text-[4rem]"><CountUp value={a} /><span className="text-[0.55em] font-medium text-muted">%</span></p>
        <p className="num pb-1 text-right text-sm">
          {planned !== null ? <span className="block text-muted">{fmtNumber(planned, 1)}% planned</span> : <span className="block text-muted">No planned dates</span>}
          {gap !== null ? <span className={cn('block font-semibold', gap > 0 ? 'text-danger' : 'text-ok')}>{gap === 0 ? 'On plan' : `${fmtNumber(Math.abs(gap), 1)} points ${gap > 0 ? 'behind' : 'ahead'}`}</span> : null}
        </p>
      </div>
      <div aria-hidden="true" className="relative mt-3 h-2.5 rounded-full bg-sunken print:border print:border-rule">
        <div className="bar-in absolute inset-y-0 left-0 rounded-full bg-ok" style={{ width: at(a) }} />
        {planned !== null ? <div className="absolute -inset-y-1 w-[3px] rounded-full bg-gold" style={{ left: `calc(${at(planned)} - 1px)` }} /> : null}
      </div>
      </div>
    </div>
  );
}

export type HeroFigure = { label: string; value: number | string; href?: string; tone?: 'danger' | 'warn' | 'ok' };

/** Figures on the hero. One with an address leads to the rows behind it. */
export function HeroFigures({ items, label }: { items: HeroFigure[]; label: string }) {
  if (!items.length) return null;
  const ink = { danger: 'text-danger', warn: 'text-warn', ok: 'text-ok' };
  return (
    <ul aria-label={label} className={cn('grid gap-2 sm:gap-3', items.length % 3 === 1 ? 'grid-cols-2' : 'grid-cols-3', items.length > 3 ? 'sm:grid-cols-[repeat(auto-fit,minmax(8rem,1fr))]' : 'sm:grid-cols-[repeat(3,minmax(8rem,14rem))]')}>
      {items.map((f) => {
        const body = <><span className={cn('num block text-2xl leading-tight font-semibold tracking-tight sm:text-[1.75rem]', f.tone && ink[f.tone])}>{typeof f.value === 'number' ? <CountUp value={f.value} /> : f.value}</span><span className="block text-xs leading-tight text-muted sm:text-sm">{f.label}</span></>;
        const box = 'block h-full rounded-lg bg-paper px-3 py-2.5 shadow-card sm:px-4 sm:py-3';
        return <li key={f.label}>{f.href ? <a href={f.href} className={cn(box, 'tap card-lift')}>{body}</a> : <div className={box}>{body}</div>}</li>;
      })}
    </ul>
  );
}

/** The next step, on a bright card that lies over the edge of the hero. Rung when `ring` says that a decision or an overdue matter is the reader's. */
export function StepCard({ text, holder, mine, idle, ring, children }: { text?: React.ReactNode; holder?: string | null; mine?: boolean; idle?: boolean; /** the reader's own decision, or overdue */ ring?: boolean; children?: React.ReactNode }) {  if (!text && !children) return null;
  const yours = mine && !idle;
  const card = (
    <section aria-label={idle ? 'Status' : yours ? 'Your next step' : 'Next step'} className={cn('card relative overflow-hidden rounded-lg px-4 py-4 shadow-raised sm:px-6 sm:py-5', yours && 'pl-5 before:absolute before:inset-y-0 before:left-0 before:w-1 before:bg-gold sm:pl-7')}>
      <p className={cn('text-sm font-medium', yours ? 'text-gold-ink' : 'text-muted')}>{idle ? 'Status' : yours ? 'Your next step' : 'Next step'}</p>
      {text ? <p className="mt-1 max-w-4xl text-lg leading-snug font-semibold tracking-[-0.012em] sm:text-xl">{text}</p> : null}
      {holder && !yours ? <p className="mt-1 text-sm text-muted">With {holder}</p> : null}
      {children ? <div className="mt-3 flex flex-wrap items-start gap-2 empty:hidden">{children}</div> : null}
    </section>
  );
  const over = 'relative z-10 -mt-10 mx-2 sm:mx-5 print:hidden';
  return yours ? <AttentionRing on={ring} className={over}>{card}</AttentionRing> : <div className={cn(over, 'mb-5')}>{card}</div>;
}
