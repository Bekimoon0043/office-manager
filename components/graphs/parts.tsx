import * as React from 'react';
import Link from 'next/link';
import { cn } from '@/lib/utils';
import { Reveal } from '@/components/motion/reveal';
import type { Ink } from '@/components/graphs/donut';

/** A card that holds one picture. The title says what it answers. */
export function ChartCard({ title, note, action, children, className }: { title: string; note?: React.ReactNode; action?: React.ReactNode; children: React.ReactNode; className?: string }) {
  return (
    <section className={cn('card enter flex min-w-0 flex-col rounded-lg print:break-inside-avoid', className)}>
      <div className="flex flex-wrap items-start justify-between gap-x-3 px-4 pt-3.5 sm:px-5">
        <div className="min-w-0"><h2 className="text-base">{title}</h2>{note ? <p className="text-sm text-muted">{note}</p> : null}</div>{action}
      </div>
      <Reveal className="flex flex-1 flex-col justify-start">{children}</Reveal>
    </section>
  );
}

export type Column = {
  key: string; label: string; /** said in full to screen readers and on hover */ name: string; value: number;
  /** the whole this column is part of: the rest stays an empty frame */ of?: number; ink?: Ink; href?: string;
};

/** Blocks side by side, for days and months. The front face of a block starts at zero and shows its value. */
export function Columns({ items, unit, height = 116, few }: { items: Column[]; unit: [string, string]; height?: number; /** on phones only the last ones fit */ few?: number }) {
  const top = Math.max(1, ...items.map((x) => x.of ?? x.value)), px = (v: number) => Math.round((v / top) * height);
  return (
    <ol className="flex items-end gap-1 px-4 pt-5 pb-3 sm:px-5">
      {items.map((x, i) => {
        const says = `${x.name}: ${x.value}${x.of !== undefined ? ` of ${x.of}` : ''} ${unit[(x.of ?? x.value) === 1 ? 0 : 1]}`;
        const body = (
          <span title={says} className="group flex flex-col items-center">
            <span className="sr-only">{says}</span>
            <span aria-hidden="true" className={cn('num mb-2.5 text-xs font-semibold', x.value ? '' : 'font-normal text-muted')}>{x.value}</span>
            <span aria-hidden="true" className="relative flex w-full justify-center" style={{ height }}>
              {x.of ? <span className="absolute bottom-0 w-[62%] max-w-6 border border-b-0 border-control/60 bg-sunken/60" style={{ height: px(x.of) }} /> : null}
              {x.value ? <span className="rise-block absolute bottom-0 w-[62%] max-w-6" style={{ height: Math.max(3, px(x.value)), '--at': `${i * 35}ms` } as React.CSSProperties}><span className="block-3d block h-full transition-[filter] duration-150 group-hover:brightness-110" style={{ '--c': `var(--${x.ink ?? 'chart-1'})` } as React.CSSProperties} /></span> : null}
            </span>
            <span aria-hidden="true" className="num w-full border-t border-control pt-1.5 text-center text-[0.6875rem] leading-tight text-muted">{x.label}</span>
          </span>
        );
        return <li key={x.key} className={cn('min-w-0 flex-1', few && i < items.length - few ? 'max-sm:hidden' : '')}>{x.href ? <Link href={x.href} className="tap block rounded-sm">{body}</Link> : body}</li>;
      })}
    </ol>
  );
}

export type Bar = { label: string; value: number; href?: string; /** the part of the bar that needs attention, in words and red */ late?: number; text?: React.ReactNode };

/** Amounts compared with each other, one line each on the same scale. */
export function Bars({ items, unit, most, lateWord = 'late' }: { items: Bar[]; unit: [string, string]; most?: number; lateWord?: string }) {
  const top = most ?? Math.max(1, ...items.map((x) => x.value));
  return (
    <ul className="grid gap-1 px-2 py-3 text-sm sm:px-3">
      {items.map((x, i) => {
        const row = (
          <>
            <span className="flex items-baseline justify-between gap-3"><span className="min-w-0 truncate font-medium">{x.label}</span><span className="num shrink-0">{x.late ? <span className="mr-2 font-semibold text-danger">{x.late} {lateWord}</span> : null}{x.text ?? <><span className="font-semibold">{x.value}</span><span className="sr-only"> {unit[x.value === 1 ? 0 : 1]}</span></>}</span></span>
            <span aria-hidden="true" className="mt-1.5 flex h-2.5 overflow-hidden rounded-r-[4px] bg-sunken shadow-[inset_0_1px_2px_rgb(5_30_16/.14)]">
              <span className="bar-in flex h-full gap-0.5" style={{ width: `${Math.min(100, (x.value / top) * 100)}%`, animationDelay: `${120 + i * 50}ms` }}>
                {x.late ? <span className="h-full bg-danger bg-linear-to-b from-white/35 via-transparent to-black/20" style={{ width: `${(x.late / x.value) * 100}%` }} /> : null}
                {x.value > (x.late ?? 0) ? <span className="h-full flex-1 rounded-r-[4px] bg-(--chart-1) bg-linear-to-b from-white/35 via-transparent to-black/20" /> : null}
              </span>
            </span>
          </>
        );
        return <li key={`${x.label}${i}`}>{x.href ? <Link href={x.href} className="tap block rounded-sm px-2 py-1.5 transition-colors duration-100 hover:bg-ground">{row}</Link> : <div className="px-2 py-1.5">{row}</div>}</li>;
      })}
    </ul>
  );
}
