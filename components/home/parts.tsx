import * as React from 'react';
import Link from 'next/link';
import { ArrowRight, ClipboardPen, FilePlus2, FolderPlus, ListPlus } from 'lucide-react';
import { LinkPending } from '@/components/link-pending';
import { AttentionRing } from '@/components/motion/attention-ring';
import { Coin } from '@/components/brand';
import { Tilt } from '@/components/motion/tilt';
import { CountUp } from '@/components/motion/count-up';
import { SettledList } from '@/components/motion/settled-list';
import { Button } from '@/components/ui/button';
import { eventText } from '@/lib/events';
import { COMPANY_TZ, fmtDateTime, fmtRelative } from '@/lib/format';
import { subjectHref } from '@/lib/labels';
import { cn } from '@/lib/utils';

export type Figure = { label: string; value: number; href?: string; tone?: 'danger' | 'warn'; note?: string };

/** Morning, afternoon or evening in company time. */
export function greeting(now = new Date()): string {
  const h = Number(new Intl.DateTimeFormat('en-GB', { timeZone: COMPANY_TZ, hour: '2-digit', hour12: false }).format(now)) % 24;
  return h >= 5 && h < 12 ? 'Good morning' : h >= 12 && h < 17 ? 'Good afternoon' : 'Good evening';
}

/** The green room at the top of Home and Dashboard: who, how much, and the figures on glass. */
export function Hero({ kicker, title, lead, figures, figuresLabel, children }: {
  kicker: React.ReactNode; title: string; lead?: React.ReactNode; figures: Figure[]; figuresLabel: string;
  /** the one thing to look at first */
  children?: React.ReactNode;
}) {
  return (
    <Tilt as="header" flat max={4} className="on-chrome relative isolate mb-5 overflow-hidden rounded-xl p-4 shadow-raised sm:p-6 lg:p-7">
      <div aria-hidden="true" className="absolute inset-0 -z-10 bg-[radial-gradient(90%_140%_at_85%_-20%,var(--chrome-active),transparent_65%),radial-gradient(60%_90%_at_0%_110%,rgb(217_180_143/.10),transparent_70%)] print:hidden" />
      <div
        aria-hidden="true"
        className="pointer-events-none absolute inset-0 -z-10 bg-cover bg-[center_right] opacity-25 mix-blend-screen print:hidden"
        style={{ backgroundImage: "url('/brand/luxurycon-hero.webp')" }}
      />
      <Coin className="pointer-events-none absolute -top-10 -right-14 -z-10 w-72 opacity-[.13] select-none lg:-top-16 lg:-right-10 lg:w-[26rem] print:hidden" />
      <div className={cn('grid items-center gap-x-8 gap-y-4', children ? 'lg:grid-cols-[minmax(0,2fr)_minmax(0,3fr)]' : '')}>
        <div className="min-w-0">
          <p className="num text-[0.8125rem] font-medium text-muted">{kicker}</p>
          <h1 className="mt-1 text-[1.5rem] leading-tight break-words lg:text-[2.125rem]">{title}</h1>
          {lead ? <p className="mt-1.5 text-muted lg:text-base">{lead}</p> : null}
        </div>
        {children}
      </div>
      <ul aria-label={figuresLabel} className={cn('mt-4 grid gap-1.5 sm:mt-6 sm:gap-3', figures.length === 4 ? 'grid-cols-2 lg:grid-cols-4' : figures.length === 5 ? 'grid-cols-3 min-[360px]:grid-cols-5' : 'grid-cols-3 lg:grid-cols-6')}>
        {figures.map((f) => {
          const box = cn('relative flex h-full flex-col rounded-md bg-paper/60 px-2 py-2 ring-1 ring-rule sm:rounded-lg sm:px-4 sm:py-3', f.href ? 'tap group card-lift overflow-hidden hover:bg-sunken/70' : '');
          const body = (
            <>
              <span className={cn('num text-xl leading-none font-semibold tracking-tight sm:text-[1.75rem]', f.value > 0 && f.tone === 'danger' ? 'text-danger' : f.value > 0 && f.tone === 'warn' ? 'text-warn' : '')}><CountUp value={f.value} /></span>
              <span className="mt-1.5 text-xs text-muted sm:text-sm">{f.label}</span>
              {f.note ? <span className={cn('mt-0.5 text-xs text-muted', figures.length === 4 ? '' : 'max-sm:hidden')}>{f.note}</span> : null}
              {f.href ? <><ArrowRight aria-hidden="true" className="absolute top-3.5 right-3 size-4 text-muted transition-transform duration-200 ease-(--ease-spring) group-hover:translate-x-0.5 max-sm:hidden" /><LinkPending /></> : null}
            </>
          );
          return <li key={f.label} className="enter min-w-0">{f.href ? <Tilt max={7} className="h-full rounded-md sm:rounded-lg"><Link href={f.href} className={box}>{body}</Link></Tilt> : <div className={box}>{body}</div>}</li>;
        })}
      </ul>
    </Tilt>
  );
}

/** The one thing to look at first: what, why now, and the button that goes there. */
export function FocusCard({ label, refText, title, text, href, button, due, late, ring }: {
  label: string; refText?: React.ReactNode; title: string; text: React.ReactNode; href: string; button: string; due?: React.ReactNode; late?: boolean;
  /** see AttentionRing for when */
  ring?: boolean;
}) {
  return (
    <AttentionRing on={ring} className="mb-0">
      <Tilt max={2.5} className="rounded-lg">
      <section aria-label={label} className="rounded-lg bg-paper p-4 shadow-raised ring-1 ring-gold/40 sm:p-5">
        <p className="flex flex-wrap items-center gap-x-2.5 gap-y-1 text-sm"><span className="font-semibold text-gold">{label}</span><span className="num text-muted">{refText}</span></p>
        <h2 className="mt-1 line-clamp-2 text-lg leading-snug break-words lg:text-xl">{title}</h2>
        <p className="mt-1 line-clamp-3 text-sm">{text}</p>
        <div className="mt-3 flex flex-wrap items-center gap-x-4 gap-y-2">
          <Button asChild variant="primary"><Link href={href} className="relative">{button}<ArrowRight aria-hidden="true" /><LinkPending /></Link></Button>
          {due ? <span className={cn('num text-sm', late ? 'font-semibold text-danger' : 'text-muted')}>{due}</span> : null}
        </div>
      </section>
      </Tilt>
    </AttentionRing>
  );
}

const NEW = [
  { href: '/tasks/new', label: 'New task', text: 'Give work to someone', icon: ListPlus },
  { href: '/reports/log', label: 'Daily log', text: 'Say what happened today', icon: ClipboardPen },
  { href: '/assist?view=send', label: 'Send a file', text: 'A letter, offer or photo', icon: FilePlus2 },
  { href: '/projects/new', label: 'Propose project', text: 'Start a new opportunity', icon: FolderPlus },
];

/** What anyone can start at any time. */
export function QuickActions() {
  return (
    <ul aria-label="Start something" className="grid grid-cols-2 gap-3 xl:grid-cols-4">
      {NEW.map(({ href, label, text, icon: Icon }) => (
        <li key={href} className="enter">
          <Tilt max={7} className="h-full rounded-lg"><Link href={href} className="tap card card-lift group relative flex h-full items-center gap-3 overflow-hidden rounded-lg px-3 py-3 sm:px-4">
            <span aria-hidden="true" className="inline-flex size-10 shrink-0 items-center justify-center rounded-sm bg-brand-soft text-brand transition-colors duration-150 group-hover:bg-brand group-hover:text-on-brand"><Icon className="size-5" /></span>
            <span className="min-w-0"><span className="block leading-tight font-semibold">{label}</span><span className="mt-0.5 block text-xs text-muted max-sm:hidden xl:max-2xl:hidden">{text}</span></span>
            <LinkPending />
          </Link></Tilt>
        </li>
      ))}
    </ul>
  );
}

/** The first rows of a long list. A settled row folds away; the rest stay one tap away. */
export function Folded({ rows, shown = 6 }: { rows: React.ReactElement[]; shown?: number }) {
  return (
    <>
      <SettledList>{rows.slice(0, shown)}</SettledList>
      {rows.length > shown ? (
        <details>
          <summary className="flex cursor-pointer items-center px-4 text-sm font-semibold text-brand hover:bg-ground focus-visible:-outline-offset-2 sm:px-5">Show {rows.length - shown} more</summary>
          <div className="border-t border-rule">{rows.slice(shown)}</div>
        </details>
      ) : null}
    </>
  );
}

export type Change = { seq: number; at: string; actor: string | null; action: string; subject_type: string; subject_id: string; subject_ref: string | null; title: string | null };

/** What colleagues did, newest first, on one line of time. */
export function Changes({ items, now }: { items: Change[]; now?: Date }) {
  return (
    <ol className="py-2">
      {items.map((c, i) => (
        <li key={c.seq} className="enter-row relative">
          <span aria-hidden="true" className={cn('absolute top-0 bottom-0 left-[1.4rem] w-px bg-rule sm:left-[1.65rem]', i === 0 ? 'top-5' : '', i === items.length - 1 ? 'bottom-auto h-5' : '')} />
          <span aria-hidden="true" className={cn('absolute top-4 left-[1.15rem] size-2 rounded-full ring-4 ring-paper sm:left-[1.4rem]', i === 0 ? 'bg-gold' : 'bg-control')} />
          <Link href={subjectHref(c.subject_type, c.subject_id) ?? '/'} className="tap relative block py-2 pr-4 pl-11 text-sm transition-colors duration-100 hover:bg-ground focus-visible:-outline-offset-2 sm:pl-12">
            <span className="block"><span className="font-semibold">{c.actor ?? 'The platform'}</span> {eventText(c.action)}</span>
            <span className="block text-muted">{c.title ?? c.subject_ref} · <span className="num" title={fmtDateTime(c.at)}>{fmtRelative(c.at, now)}</span></span>
            <LinkPending />
          </Link>
        </li>
      ))}
    </ol>
  );
}
