'use client';

import * as React from 'react';
import { fmtDate, fmtDay, fmtNumber } from '@/lib/format';
import { Table, Td, Th, Tr } from '@/components/ui/table';

export type MoneyWeeks = { currency: string; weeks: Array<{ week: number; from: string; in: number; out: number }>; overdue_in: number; overdue_out: number; undated_in: number; undated_out: number };

const short = (n: number) => n >= 1e6 ? `${fmtNumber(n / 1e6, 1)} M` : n >= 1000 ? `${fmtNumber(n / 1000, 0)} k` : fmtNumber(n, 0);

/** Recorded money coming in and going out by due week, for one currency. Two bars per week on one scale. */
export function WeeksChart({ data }: { data: MoneyWeeks }) {
  const [at, setAt] = React.useState<number | null>(null);
  const W = 640, H = 200, L = 52, R = 8, T = 12, B = 28;
  const max = Math.max(1, ...data.weeks.flatMap((w) => [Number(w.in), Number(w.out)]));
  const step = (W - L - R) / data.weeks.length, bar = Math.min(16, step / 2 - 3);
  const y = (n: number) => T + (1 - n / max) * (H - T - B);
  const column = (x: number, n: number) => { const top = y(n), h = H - B - top, r = Math.min(3, h); return h <= 0 ? '' : `M${x},${H - B}V${top + r}q0,${-r} ${r},${-r}h${bar - 2 * r}q${r},0 ${r},${r}V${H - B}Z`; };
  const cur = at === null ? null : data.weeks[at];
  function move(e: React.PointerEvent<SVGSVGElement>) {
    const box = e.currentTarget.getBoundingClientRect(), i = Math.floor((((e.clientX - box.left) / box.width) * W - L) / step);
    setAt(i >= 0 && i < data.weeks.length ? i : null);
  }
  function key(e: React.KeyboardEvent) {
    if (e.key !== 'ArrowLeft' && e.key !== 'ArrowRight') return; e.preventDefault();
    setAt(at === null ? 0 : Math.max(0, Math.min(data.weeks.length - 1, at + (e.key === 'ArrowRight' ? 1 : -1))));
  }
  const total = (k: 'in' | 'out') => data.weeks.reduce((s, w) => s + Number(w[k]), 0);
  return (
    <div className="border-b border-rule px-4 py-3">
      <div className="flex flex-wrap items-baseline justify-between gap-x-6 gap-y-1 text-sm">
        <h3 className="text-base">{data.currency}</h3>
        <p className="flex gap-4"><span className="inline-flex items-center gap-2"><span aria-hidden="true" className="size-3 bg-brand" />Coming in</span><span className="inline-flex items-center gap-2"><span aria-hidden="true" className="size-3 bg-gold" />Going out</span></p>
      </div>
      <p aria-live="polite" className="num mt-1 min-h-10 text-sm sm:min-h-5">{cur ? <><span className="font-semibold">Week of {fmtDate(cur.from)}</span>: in {fmtNumber(cur.in)}, out {fmtNumber(cur.out)} {data.currency}</> : <span className="text-muted">13 weeks: in {fmtNumber(total('in'))}, out {fmtNumber(total('out'))} {data.currency}</span>}</p>
      <svg viewBox={`0 0 ${W} ${H}`} className="mt-1 w-full max-w-3xl touch-pan-y" role="img" tabIndex={0} aria-label={`${data.currency} due by week. Use the arrow keys to read each week.`} onPointerMove={move} onPointerLeave={() => setAt(null)} onKeyDown={key} onBlur={() => setAt(null)}>
        {at !== null ? <rect x={L + at * step} y={T} width={step} height={H - T - B} className="fill-ground" /> : null}
        {[0, 0.5, 1].map((f) => <g key={f}><line x1={L} x2={W - R} y1={y(max * f)} y2={y(max * f)} className="stroke-rule" strokeWidth={1} /><text x={L - 6} y={y(max * f) + 4} textAnchor="end" className="num fill-muted text-[19px] sm:text-[11px]">{short(max * f)}</text></g>)}
        {data.weeks.map((w, i) => { const x = L + i * step + step / 2; return <g key={w.week}><path d={column(x - bar - 1, Number(w.in))} className="fill-brand" /><path d={column(x + 1, Number(w.out))} className="fill-gold" />{i % 4 === 0 ? <text x={i === 12 ? W - R : x} y={H - 8} textAnchor={i === 12 ? 'end' : 'middle'} className="fill-muted text-[19px] sm:text-[11px]">{fmtDay(w.from)}</text> : null}</g>; })}
      </svg>
      {([['Already overdue', data.overdue_in, data.overdue_out], ['Without a date', data.undated_in, data.undated_out]] as const).map(([label, i, o]) => Number(i) || Number(o) ? <p key={label} className="num text-sm"><span className="font-semibold">{label}</span>, not in the chart: in {fmtNumber(i)}, out {fmtNumber(o)} {data.currency}</p> : null)}
      <details className="mt-2 text-sm"><summary className="tap flex min-h-11 cursor-pointer items-center font-semibold text-brand">Show as a table</summary>
        <div className="mt-2 max-w-lg"><Table label={`${data.currency} due by week`} head={<><Th>Week from</Th><Th num>In</Th><Th num>Out</Th></>}>
          {data.weeks.map((w) => <Tr key={w.week}><Td>{fmtDate(w.from)}</Td><Td num>{fmtNumber(w.in)}</Td><Td num>{fmtNumber(w.out)}</Td></Tr>)}
        </Table></div>
      </details>
    </div>
  );
}
