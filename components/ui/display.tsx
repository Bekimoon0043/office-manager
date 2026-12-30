import * as React from 'react';
import Link from 'next/link';
import { ArrowLeft, ArrowRight, CircleAlert, CircleCheck, Info, TriangleAlert } from 'lucide-react';
import { LinkPending } from '@/components/link-pending';
import { Tilt } from '@/components/motion/tilt';
import { CountUp } from '@/components/motion/count-up';
import { StatusChange } from '@/components/motion/status-change';
import { cn } from '@/lib/utils';
import { stateLabel, type Tone } from '@/lib/labels';

const TONES: Record<Tone, string> = {
  neutral: 'text-muted bg-sunken',
  ok: 'text-ok bg-ok-soft',
  warn: 'text-warn bg-warn-soft',
  danger: 'text-danger bg-danger-soft',
  info: 'text-info bg-info-soft',
  gold: 'text-gold-ink bg-gold-soft',
};
const EDGES: Record<Tone, string> = {
  neutral: 'border-rule', ok: 'border-ok/40', warn: 'border-warn/40', danger: 'border-danger/40', info: 'border-info/40', gold: 'border-gold/50',
};
const ICONS = { neutral: Info, ok: CircleCheck, warn: TriangleAlert, danger: CircleAlert, info: Info, gold: Info } satisfies Record<Tone, unknown>;

/** The card every block sits on. */
export const CARD = 'card rounded-lg';
const BADGE = 'inline-flex items-center gap-1.5 whitespace-nowrap rounded-full px-2 py-0.5 text-xs font-semibold leading-4';
const GOLD_EDGE = 'before:absolute before:inset-y-3 before:left-0 before:w-[3px] before:rounded-r-full before:bg-gold';

export function Badge({ tone = 'neutral', children, className }: { tone?: Tone; children: React.ReactNode; className?: string }) {
  return (
    <span className={cn(BADGE, TONES[tone], className)}>
      <span aria-hidden="true" className="size-1.5 shrink-0 rounded-full bg-current" />
      {children}
    </span>
  );
}

/** A status with its own words, for what StateBadge has no kind for. Shows its change as StateBadge does. */
export function LiveBadge({ tone = 'neutral', label }: { tone?: Tone; label: string }) {
  return <StatusChange label={label} className={cn(BADGE, TONES[tone])} />;
}

/** The status of a record. When a refresh changes it, the change is shown. */
export function StateBadge({ kind, state }: { kind: Parameters<typeof stateLabel>[0]; state: string | null | undefined }) {
  const s = stateLabel(kind, state);
  return <StatusChange label={s.label} className={cn(BADGE, TONES[s.tone])} />;
}

/** A card with a heading. Rows inside are separated by lines. */
export function Section({
  title, count, action, children, className, id,
}: {
  title?: React.ReactNode; count?: number; action?: React.ReactNode; children: React.ReactNode; className?: string; id?: string;
}) {
  return (
    <section
      id={id}
      className={cn(CARD, 'enter overflow-hidden [&>:last-child]:border-b-0 [&>:is(ul,ol,dl):last-child>:last-child]:border-b-0 print:break-inside-avoid-page print:overflow-visible', className)}
    >
      {title ? (
        <div className="flex min-h-14 flex-wrap items-center justify-between gap-x-3 gap-y-1 border-b border-rule px-4 py-2 sm:px-5">
          <h2 className="flex items-center gap-2 text-base">
            {title}
            {count !== undefined ? <span className="num rounded-full bg-sunken px-2 text-xs leading-5 font-semibold tracking-normal text-muted">{count}</span> : null}
          </h2>
          {action}
        </div>
      ) : null}
      {children}
    </section>
  );
}

/** A sprig after the leaves of the company shield, drawn once in a single line. */
function Leaf({ className }: { className?: string }) {
  const line = 'motion-safe:animate-[draw_900ms_var(--ease-standard)_backwards]';
  return (
    <svg viewBox="0 0 48 48" fill="none" stroke="currentColor" strokeWidth={1.5} strokeLinecap="round" aria-hidden="true" className={className}>
      {[
        'M7 42C15 37 21 30 24 20C25.500 15 28 9 34 7C39 5.500 42 9 40 12.500C38.500 15 35 14 35.500 11.500',
        'M22 26C15 27 9 23 10 17C10.800 13 15.500 13 15.500 16.500C15.500 18.500 13.500 19 12.900 17.700',
        'M18 33C25 35 33 33 35 27C36.200 23 32 21 30.500 24C29.700 25.800 31.300 27 32.400 26',
      ].map((d, i) => <path key={d} d={d} pathLength={1} strokeDasharray={1} className={line} style={{ animationDelay: `${i * 160}ms` }} />)}
    </svg>
  );
}

/** Nothing here, and why. */
export function Empty({ children }: { children: React.ReactNode }) {
  return (
    <div className="flex items-center gap-4 px-4 py-6 text-sm text-muted sm:px-5">
      <Leaf className="w-10 shrink-0 text-gold print:hidden" />
      <div className="max-w-prose">{children}</div>
    </div>
  );
}

export function PageHeader({
  title, kicker, actions, back, state, children,
}: {
  title: React.ReactNode; kicker?: React.ReactNode; actions?: React.ReactNode;
  /** the status badges of a record. They always sit under the title. */
  state?: React.ReactNode;
  /** the list or record this page belongs to */
  back?: { href: string; label: string }; children?: React.ReactNode;
}) {
  return (
    <header className="mb-6">
      {back ? (
        <Link href={back.href} className="tap relative -mt-2 mb-1 inline-flex items-center gap-1.5 text-sm font-medium text-muted hover:text-ink print:hidden">
          <ArrowLeft className="size-4" aria-hidden="true" />{back.label}<LinkPending />
        </Link>
      ) : null}
      {kicker ? <p className="num mb-1.5 text-[0.8125rem] font-medium text-muted">{kicker}</p> : null}
      <div className="flex flex-wrap items-start justify-between gap-x-6 gap-y-3">
        <div className="min-w-0">
          <h1 className="max-w-4xl text-[1.625rem] break-words lg:text-[2rem]">{title}</h1>
          {state ? <div className="mt-2 flex flex-wrap items-center gap-2 empty:hidden">{state}</div> : null}
        </div>
        {actions ? <div className="flex flex-wrap items-center gap-2">{actions}</div> : null}
      </div>
      {children}
    </header>
  );
}

/**
 * A record in two columns on wide screens: the content and work, then facts, people and history.
 * On phones and small screens the side follows the main column. Spacing between blocks is set here.
 */
export function Split({ side, children, sideLabel = 'Details', className }: { side: React.ReactNode; children: React.ReactNode; sideLabel?: string; className?: string }) {
  return (
    <div className={cn('grid items-start gap-5 xl:grid-cols-[minmax(0,1fr)_22rem] print:block', className)}>
      <div className="flex min-w-0 flex-col gap-5 [&>*]:mb-0">{children}</div>
      <aside aria-label={sideLabel} className="flex min-w-0 flex-col gap-5 print:mt-5 [&>*]:mb-0">{side}</aside>
    </div>
  );
}

/** Label and value pairs, in two columns where there is room. */
export function Facts({ items, className }: { items: Array<[string, React.ReactNode] | null | false | undefined>; className?: string }) {
  const rows = items.filter((x): x is [string, React.ReactNode] => Array.isArray(x) && x[1] !== null && x[1] !== undefined && x[1] !== '');
  if (!rows.length) return null;
  return (
    <div className="@container">
      <dl className={cn('grid grid-cols-1 gap-x-6 px-4 py-2 sm:px-5 @2xl:grid-cols-2', className)}>
        {rows.map(([k, v]) => (
          <div key={k} className="flex gap-3 py-1.5 text-sm">
            <dt className="w-28 shrink-0 text-muted @sm:w-36">{k}</dt>
            <dd className="min-w-0 break-words">{v}</dd>
          </div>
        ))}
      </dl>
    </div>
  );
}

/**
 * The panel that opens every record: what happens next, in one sentence, and who holds it. It is
 * green with the bronze line only when the move is the viewer's. Then the text is a command and the
 * buttons perform exactly that step. idle: nothing is due, the text only says how things stand.
 */
export function NextStep({ text, holder, mine: yours, idle, label, children }: { /** replaces "Next step", on a list that names the record to open first */ label?: string; text?: React.ReactNode; holder?: string | null; mine?: boolean; idle?: boolean; children?: React.ReactNode }) {
  const mine = yours && !idle;
  if (!text && !children) return null;
  return (
    <div className={cn('relative mb-5 overflow-hidden rounded-lg px-4 py-4 sm:px-6 sm:py-5 enter print:hidden', mine ? 'on-chrome pl-6 shadow-raised before:absolute before:inset-y-0 before:left-0 before:w-1 before:bg-gold sm:pl-7' : 'card')}>
      <p className={cn('text-sm font-medium', mine ? 'text-gold' : 'text-muted')}>{label ?? (idle ? 'Status' : mine ? 'Your next step' : 'Next step')}</p>
      {text ? <p className="mt-1 max-w-3xl text-lg leading-snug font-semibold tracking-[-0.012em] sm:text-xl">{text}</p> : null}
      {holder && !mine ? <p className="mt-1 text-sm text-muted">With {holder}</p> : null}
      {children ? <div className="mt-3 flex flex-wrap items-start gap-2 empty:hidden">{children}</div> : null}
    </div>
  );
}

/** One row of a work list: reference, title, state and the single thing to do. */
export function RowLink({
  href, refText, title, meta, right, emphasis,
}: {
  /** without an address the row is plain text, for a record this reader may not open */
  href: string | null; refText?: string | null; title: React.ReactNode; meta?: React.ReactNode; right?: React.ReactNode; emphasis?: boolean;
}) {
  const box = cn('relative flex flex-col gap-2 enter-row border-b border-rule px-4 py-3 sm:flex-row sm:items-start sm:gap-4 sm:px-5', emphasis ? GOLD_EDGE : '');
  const body = (
    <>
      <div className="w-full min-w-0 sm:flex-1">
        {refText ? <p className="num mb-0.5 text-xs text-muted">{refText}</p> : null}
        <p className="leading-snug font-semibold break-words">{title}</p>
        {meta ? <div className="mt-1 flex flex-wrap items-center gap-x-3 gap-y-1 text-sm text-muted">{meta}</div> : null}
      </div>
      {right ? <div className="flex flex-wrap items-center gap-x-3 gap-y-1.5 text-sm empty:hidden sm:max-w-[45%] sm:shrink-0 sm:flex-col sm:flex-nowrap sm:items-end sm:text-right">{right}</div> : null}
    </>
  );
  return href ? <Link href={href} className={cn('tap transition-colors duration-100 hover:bg-ground active:bg-sunken focus-visible:-outline-offset-2', box)}>{body}<LinkPending /></Link> : <div className={box}>{body}</div>;
}

/** A row that holds its own content or actions. Use as="li" inside a list. */
export function Row({ as: Tag = 'div', emphasis, className, children }: { as?: 'div' | 'li'; emphasis?: boolean; className?: string; children: React.ReactNode }) {
  return (
    <Tag className={cn('enter-row relative border-b border-rule px-4 py-3 text-sm sm:px-5', emphasis ? GOLD_EDGE : '', className)}>{children}</Tag>
  );
}

export type Stat = { label: string; value: React.ReactNode; note?: React.ReactNode; href?: string; tone?: Tone; current?: boolean };

/** Headline figures. A tile with an address opens the list behind the figure. */
export function StatTiles({ items, className, label = 'Key figures' }: { items: Array<Stat | null | false | undefined>; className?: string; label?: string }) {
  const tiles = items.filter((x): x is Stat => Boolean(x));
  if (!tiles.length) return null;
  const ink: Record<Tone, string> = { neutral: '', ok: 'text-ok', warn: 'text-warn', danger: 'text-danger', info: 'text-info', gold: 'text-gold-ink' };
  return (
    <ul aria-label={label} className={cn('mb-5 grid grid-cols-2 gap-3 sm:grid-cols-[repeat(auto-fit,minmax(10rem,1fr))]', className)}>
      {tiles.map((t) => {
        const body = (
          <>
            <span className={cn('block text-sm text-muted', t.href ? 'pr-5' : '')}>{t.label}</span>
            <span className={cn('num mt-auto block pt-1 text-[1.75rem] leading-tight font-semibold tracking-tight break-words', ink[t.tone ?? 'neutral'])}>{typeof t.value === 'number' ? <CountUp value={t.value} /> : t.value}</span>
            {t.note ? <span className="mt-1 block text-xs text-muted">{t.note}</span> : null}
          </>
        );
        const box = cn(CARD, 'relative flex h-full flex-col px-4 py-3', t.current ? 'bg-brand-soft ring-1 ring-brand' : '');
        return (
          <li key={t.label} className="enter">
            {t.href ? (
              <Tilt max={7} className="h-full rounded-lg"><Link href={t.href} aria-current={t.current ? 'true' : undefined} className={cn('tap group card-lift overflow-hidden', box)}>
                {body}<ArrowRight className="absolute top-3.5 right-3 size-4 text-muted transition-transform duration-200 ease-(--ease-spring) group-hover:translate-x-0.5" aria-hidden="true" /><LinkPending />
              </Link></Tilt>
            ) : <div className={box}>{body}</div>}
          </li>
        );
      })}
    </ul>
  );
}

export function Notice({ tone = 'info', title, children }: { tone?: Tone; title?: string; children?: React.ReactNode }) {
  const Icon = ICONS[tone];
  return (
    <div role={tone === 'danger' ? 'alert' : 'status'} className={cn('enter mb-5 flex gap-3 rounded-lg border px-4 py-3.5 text-sm sm:px-5', TONES[tone], EDGES[tone])}>
      <Icon className="mt-px size-4.5 shrink-0" aria-hidden="true" />
      <div className="min-w-0 flex-1">
        {title ? <p className="font-semibold">{title}</p> : null}
        {children ? <div className="text-ink">{children}</div> : null}
      </div>
    </div>
  );
}

/** Progress with its figures in text. The bar is decoration; the numbers are the content. */
export function ProgressFigure({ accepted, planned, label = 'Accepted progress' }: { accepted: number | null; planned?: number | null; label?: string }) {
  const a = accepted === null ? null : Math.max(0, Math.min(100, accepted));
  return (
    <div>
      <p className="text-sm text-muted">{label}</p>
      <p className="num text-[2.25rem] leading-tight font-semibold tracking-tight">
        {a === null ? 'Not available' : <><CountUp value={Math.round(a * 10) / 10} />%</>}
        {planned !== null && planned !== undefined ? <span className="ml-2 text-sm font-normal tracking-normal text-muted">planned {Math.round(planned * 10) / 10}%</span> : null}
      </p>
      {a !== null ? (
        <div className="relative mt-2 h-2 rounded-full bg-sunken" aria-hidden="true">
          <div className="absolute inset-y-0 left-0 bar-in rounded-full bg-brand" style={{ width: `${a}%` }} />
          {planned !== null && planned !== undefined ? (
            <div className="absolute -inset-y-1 w-0.5 bg-ink ring-2 ring-paper" style={{ left: `${Math.max(0, Math.min(100, planned))}%` }} />
          ) : null}
        </div>
      ) : null}
    </div>
  );
}

export { FilterChips, Tabs } from '@/components/ui/tabs';
