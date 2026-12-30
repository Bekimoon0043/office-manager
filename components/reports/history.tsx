'use client';

import * as React from 'react';
import { fmtDate, fmtDay, fmtNumber } from '@/lib/format';
import { Table, Td, Th, Tr } from '@/components/ui/table';

type Point = { on: string; value: number | null; numerator: number | null; denominator: number | null };

/** One figure over the last days. A day without a value stays a gap in the line. */
export function FigureHistory({ points, unit, rate }: { points: Point[]; unit: string; rate: boolean }) {
  const [at, setAt] = React.useState<number | null>(null);
  const W = 640, H = 200, L = 44, R = 16, T = 12, B = 28;
  const shown = points.filter((p) => p.value !== null);
  if (shown.length < 2) return null;
  const top = rate ? 100 : Math.max(1, ...shown.map((p) => Number(p.value))) * 1.1;
  const t0 = Date.parse(points[0].on), t1 = Date.parse(points[points.length - 1].on);
  const x = (d: string) => L + ((Date.parse(d) - t0) / Math.max(1, t1 - t0)) * (W - L - R), y = (v: number) => T + (1 - Math.max(0, v) / top) * (H - T - B);
  let pen = false, last = 0;
  const path = points.map((p) => {
    const now = Date.parse(p.on); if (now - last > 86400000 * 1.5) pen = false; last = now;
    if (p.value === null) { pen = false; return ''; }
    const c = `${pen ? 'L' : 'M'}${x(p.on).toFixed(1)},${y(Number(p.value)).toFixed(1)}`; pen = true; return c;
  }).join('');
  const cur = at === null ? shown[shown.length - 1] : points[at];
  const u = unit === '%' ? '%' : ` ${unit}`;
  function move(e: React.PointerEvent<SVGSVGElement>) {
    const box = e.currentTarget.getBoundingClientRect(), px = ((e.clientX - box.left) / box.width) * W; let best = 0;
    points.forEach((p, i) => { if (Math.abs(x(p.on) - px) < Math.abs(x(points[best].on) - px)) best = i; }); setAt(best);
  }
  function key(e: React.KeyboardEvent) {
    if (e.key !== 'ArrowLeft' && e.key !== 'ArrowRight') return; e.preventDefault();
    setAt(Math.max(0, Math.min(points.length - 1, (at ?? points.length - 1) + (e.key === 'ArrowRight' ? 1 : -1))));
  }
  return (
    <div className="px-4 py-3">
      <p className="text-sm" aria-live="polite"><span className="font-semibold">{fmtDate(cur.on)}</span> <span className="num font-semibold">{cur.value === null ? 'no value' : `${fmtNumber(cur.value)}${u}`}</span>{cur.denominator ? <span className="num text-muted"> ({fmtNumber(cur.numerator)} of {fmtNumber(cur.denominator)})</span> : null}</p>
      <svg viewBox={`0 0 ${W} ${H}`} className="mt-2 w-full max-w-3xl touch-pan-y" role="img" tabIndex={0} aria-label="Value of each day. Use the arrow keys to read each day." onPointerMove={move} onPointerLeave={() => setAt(null)} onKeyDown={key} onBlur={() => setAt(null)}>
        {[0, 0.5, 1].map((f) => <g key={f}><line x1={L} x2={W - R} y1={y(top * f)} y2={y(top * f)} className="stroke-rule" strokeWidth={1} /><text x={L - 6} y={y(top * f) + 4} textAnchor="end" className="num fill-muted text-[19px] sm:text-[11px]">{fmtNumber(top * f, rate ? 0 : 1)}</text></g>)}
        <text x={L} y={H - 8} className="fill-muted text-[19px] sm:text-[11px]">{fmtDay(points[0].on)}</text><text x={W - R} y={H - 8} textAnchor="end" className="fill-muted text-[19px] sm:text-[11px]">{fmtDay(points[points.length - 1].on)}</text>
        {at !== null ? <line x1={x(cur.on)} x2={x(cur.on)} y1={T} y2={H - B} className="stroke-muted" strokeWidth={1} /> : null}
        <path d={path} fill="none" className="stroke-brand" strokeWidth={2} strokeLinejoin="round" />
        {points.map((p, i) => p.value !== null && (i === at || shown.length < 15) ? <circle key={p.on} cx={x(p.on)} cy={y(Number(p.value))} r={4} className="fill-brand stroke-paper" strokeWidth={2} /> : null)}
      </svg>
      <details className="mt-2 text-sm"><summary className="tap flex min-h-11 cursor-pointer items-center font-semibold text-brand">Show as a table</summary>
        <div className="mt-2 max-w-md"><Table label="Value of each day" head={<><Th>Day</Th><Th num>Value</Th></>}>
          {points.map((p) => <Tr key={p.on}><Td>{fmtDay(p.on)}</Td><Td num>{p.value === null ? 'No value' : `${fmtNumber(p.value)}${u}`}</Td></Tr>)}
        </Table></div>
      </details>
    </div>
  );
}
