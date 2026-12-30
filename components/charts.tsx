'use client';

import * as React from 'react';
import { fmtDate, fmtDay } from '@/lib/format';
import { Table, Td, Th, Tr } from '@/components/ui/table';

const pct = (v: number) => `${Math.round(v * 100) / 100}%`;

/** Accepted progress as a bar on a shared 0-100 scale, with the plan as an ink mark. */
export function PlanBar({ accepted, planned }: { accepted: number; planned: number | null }) {
  const clamp = (v: number) => Math.max(0, Math.min(100, v));
  return (
    <span
      role="img"
      aria-label={`Accepted ${pct(accepted)}${planned === null ? '' : `, planned ${pct(planned)}`}`}
      title={`Accepted ${pct(accepted)}${planned === null ? '' : `, planned ${pct(planned)}`}`}
      className="relative block h-3 w-full rounded-r-[4px] bg-sunken"
    >
      <span className="absolute inset-y-0 left-0 bar-in rounded-r-[4px] bg-brand" style={{ width: `${clamp(accepted)}%` }} />
      {planned !== null ? <span className="absolute -inset-y-1 w-0.5 bg-ink ring-2 ring-paper" style={{ left: `calc(${clamp(planned)}% - 1px)` }} /> : null}
    </span>
  );
}

export type ProgressPoint = { date: string; report_id: string; accepted: number; planned: number | null; baseline: number | null };

/** Accepted against planned progress, one point per daily report. Percent on a fixed 0-100 axis. */
export function ProgressTrend({ points }: { points: ProgressPoint[] }) {
  const [at, setAt] = React.useState<number | null>(null);
  const W = 640, H = 240, L = 84, R = 16, T = 18, B = 40;
  const t0 = Date.parse(points[0].date), t1 = Date.parse(points[points.length - 1].date);
  const x = (d: string) => L + (t1 === t0 ? 0 : ((Date.parse(d) - t0) / (t1 - t0)) * (W - L - R));
  const y = (v: number) => T + (1 - Math.max(0, Math.min(100, v)) / 100) * (H - T - B);
  const path = (pick: (p: ProgressPoint) => number | null) => {
    let pen = false;
    return points.map((p) => {
      const v = pick(p);
      if (v === null) { pen = false; return ''; }
      const cmd = `${pen ? 'L' : 'M'}${x(p.date).toFixed(1)},${y(v).toFixed(1)}`;
      pen = true;
      return cmd;
    }).join('');
  };
  const hasPlan = points.some((p) => p.planned !== null);
  const cur = at === null ? points[points.length - 1] : points[at];
  const gap = cur.planned === null ? null : cur.planned - cur.accepted;

  function move(e: React.PointerEvent<SVGSVGElement>) {
    const box = e.currentTarget.getBoundingClientRect();
    const px = ((e.clientX - box.left) / box.width) * W;
    let best = 0;
    points.forEach((p, i) => { if (Math.abs(x(p.date) - px) < Math.abs(x(points[best].date) - px)) best = i; });
    setAt(best);
  }
  function key(e: React.KeyboardEvent) {
    if (e.key !== 'ArrowLeft' && e.key !== 'ArrowRight') return;
    e.preventDefault();
    const from = at ?? points.length - 1;
    setAt(Math.max(0, Math.min(points.length - 1, from + (e.key === 'ArrowRight' ? 1 : -1))));
  }

  return (
    <div className="px-4 py-3">
      <div className="flex flex-wrap items-center gap-x-5 gap-y-1 text-sm" aria-live="polite">
        <span className="font-semibold">{fmtDate(cur.date)}</span>
        <span className="inline-flex items-center gap-2"><span aria-hidden="true" className="h-0.5 w-5 bg-brand" /><span className="font-semibold">{pct(cur.accepted)}</span> <span className="text-muted">accepted</span></span>
        {hasPlan ? <span className="inline-flex items-center gap-2"><span aria-hidden="true" className="w-5 border-t-2 border-dashed border-muted" /><span className="font-semibold">{cur.planned === null ? 'No plan' : pct(cur.planned)}</span> <span className="text-muted">planned</span></span> : null}
        {gap !== null ? <span className={gap > 0 ? 'font-semibold text-danger' : 'font-semibold text-ok'}>{Math.abs(Math.round(gap * 100) / 100)} points {gap > 0 ? 'behind' : 'ahead'}</span> : null}
      </div>
      <svg
        viewBox={`0 0 ${W} ${H}`} className="mt-2 w-full max-w-3xl touch-pan-y" role="img" tabIndex={0}
        aria-label={`Accepted progress from ${fmtDate(points[0].date)} to ${fmtDate(points[points.length - 1].date)}. Use the arrow keys to read each day.`}
        onPointerMove={move} onPointerLeave={() => setAt(null)} onKeyDown={key} onBlur={() => setAt(null)}
      >
        {[0, 25, 50, 75, 100].map((v) => (
          <g key={v}>
            <line x1={L} x2={W - R} y1={y(v)} y2={y(v)} className="stroke-rule" strokeWidth={1} />
            <text x={L - 6} y={y(v) + 4} textAnchor="end" className="num fill-muted text-[27px] sm:text-[11px]">{v}%</text>
          </g>
        ))}
        <text x={L} y={H - 8} className="fill-muted text-[27px] sm:text-[11px]">{fmtDay(points[0].date)}</text>
        {points.length > 1 ? <text x={W - R} y={H - 8} textAnchor="end" className="fill-muted text-[27px] sm:text-[11px]">{fmtDay(points[points.length - 1].date)}</text> : null}
        {at !== null ? <line x1={x(cur.date)} x2={x(cur.date)} y1={T} y2={H - B} className="stroke-muted" strokeWidth={1} /> : null}
        {hasPlan ? <path d={path((p) => p.planned)} fill="none" className="stroke-muted" strokeWidth={1.5} strokeDasharray="6 4" /> : null}
        <path d={path((p) => p.accepted)} fill="none" className="stroke-brand" strokeWidth={2} strokeLinejoin="round" strokeLinecap="round" />
        <circle cx={x(cur.date)} cy={y(cur.accepted)} r={5} className="fill-brand stroke-paper" strokeWidth={2} />
      </svg>
      <details className="text-sm">
        <summary className="flex cursor-pointer items-center font-semibold text-brand">Show as a table</summary>
        <Table label="Progress by report" head={<><Th>Report</Th><Th num>Accepted</Th><Th num>Planned</Th><Th num>Baseline</Th></>}>
          {[...points].reverse().map((p) => (
            <Tr key={p.report_id}>
              <Td className="num"><a href={`/reports/${p.report_id}`} className="underline underline-offset-4">{fmtDate(p.date)}</a></Td>
              <Td num>{pct(p.accepted)}</Td>
              <Td num>{p.planned === null ? 'No plan' : pct(p.planned)}</Td>
              <Td num>{p.baseline === null ? '' : `R${String(p.baseline).padStart(2, '0')}`}</Td>
            </Tr>
          ))}
        </Table>
      </details>
    </div>
  );
}
