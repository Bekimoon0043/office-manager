import Link from 'next/link';
import type { LucideIcon } from 'lucide-react';
import { ArrowRight, FileWarning, Hourglass, OctagonPause, PauseCircle, ShieldQuestion } from 'lucide-react';
import { cn } from '@/lib/utils';
import { LinkPending } from '@/components/link-pending';
import { Badge } from '@/components/ui/display';

/** The doors to the other parts of a project. */
export function AreaTiles({ items, label }: { items: Array<{ href: string; title: string; text: string; icon: LucideIcon }>; label: string }) {
  return (
    <nav aria-label={label} className="mb-3 grid grid-cols-2 gap-3 lg:grid-cols-4 print:hidden">
      {items.map(({ href, title, text, icon: Icon }) => (
        <Link key={href} href={href} className="tap card card-lift enter group rounded-lg relative flex min-h-14 items-center gap-3 px-3 py-3 sm:items-start sm:px-4 sm:py-4">
          <span className="grid size-9 shrink-0 place-items-center rounded-sm bg-brand-soft text-brand sm:size-10"><Icon className="size-5" aria-hidden="true" /></span>
          <span className="min-w-0 flex-1">
            <span className="block leading-tight font-semibold">{title}</span>
            <span className="mt-0.5 hidden text-sm leading-snug text-muted sm:block">{text}</span>
          </span>
          <ArrowRight className="hidden size-4 shrink-0 text-muted transition-transform duration-200 ease-(--ease-spring) group-hover:translate-x-0.5 xl:block" aria-hidden="true" />
          <LinkPending />
        </Link>
      ))}
    </nav>
  );
}

const ICON = { record: FileWarning, decision: Hourglass, hold: PauseCircle, stop: OctagonPause, check: ShieldQuestion } as const;
export type Block = { key: string; kind: keyof typeof ICON; 
  /** the platform refuses the next stage until this is settled */
  hard?: boolean; text: React.ReactNode; note?: React.ReactNode; action?: React.ReactNode };

/** One thing in the way, what it is about and the button that deals with it. */
export function BlockRow({ x }: { x: Block }) {
  const Icon = ICON[x.kind];
  return (
    <li className="enter-row flex flex-wrap items-center gap-x-4 gap-y-2 border-b border-rule px-4 py-3 sm:flex-nowrap sm:px-5">
      <span className={cn('grid size-9 shrink-0 place-items-center rounded-full', x.hard ? 'bg-danger-soft text-danger' : 'bg-warn-soft text-warn')}><Icon className="size-4.5" aria-hidden="true" /></span>
      <span className="min-w-0 flex-1 basis-[calc(100%-4rem)] sm:basis-0">
        <span className="flex flex-wrap items-center gap-x-2 gap-y-1"><span className="font-semibold break-words">{x.text}</span><Badge tone={x.hard ? 'danger' : 'warn'}>{x.hard ? 'Blocks' : 'Open'}</Badge></span>
        {x.note ? <span className="block text-sm text-muted">{x.note}</span> : null}
      </span>
      {x.action ? <span className="ml-13 shrink-0 sm:ml-0 print:hidden">{x.action}</span> : null}
    </li>
  );
}

/** How far something is, as a thin bar beside the words that say the same. */
export function Meter({ value, done, className }: { value: number; done?: boolean; className?: string }) {
  return (
    <span aria-hidden="true" className={cn('relative block h-1.5 overflow-hidden rounded-full bg-sunken', className)}>
      <span className={cn('bar-in absolute inset-y-0 left-0 rounded-full', done ? 'bg-ok' : 'bg-brand')} style={{ width: `${Math.max(0, Math.min(100, value))}%` }} />
    </span>
  );
}
