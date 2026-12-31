'use client';

import * as React from 'react';
import Link from 'next/link';
import { cn } from '@/lib/utils';

/** chart-1 to chart-4 tell kinds apart, in this order. The status colours are only for a state that is good or bad. */
export type Ink = 'chart-1' | 'chart-2' | 'chart-3' | 'chart-4' | 'chart-rest' | 'ok' | 'warn' | 'danger' | 'info';
export type Part = { label: string; value: number; ink: Ink; href?: string };

const R = 74, WIDTH = 34, DEPTH = 13, ROUND = 2 * Math.PI * R;

/**
 * One whole and its parts, up to six. The ring has a thickness below it, but its face is a true circle, so the
 * depth never makes a part look larger. Every part stands beside it with its number.
 */
export function Donut({ parts, unit, empty = 'Nothing to show yet.', className }: { parts: Part[]; /** one, many */ unit: [string, string]; empty?: string; className?: string }) {
  const [at, setAt] = React.useState<string | null>(null);
  const mask = `d${React.useId().replace(/\W/g, "")}`;
  const total = parts.reduce((n, p) => n + p.value, 0), share = (v: number) => `${Math.round((v / total) * 100)}%`;
  if (!total) {
    return (
      <div className={cn('flex flex-col items-center gap-x-6 gap-y-3 px-4 py-4 sm:flex-row sm:px-5', className)}>
        <svg viewBox="0 0 200 212" className="w-40 shrink-0 overflow-visible" aria-hidden="true">
          <ellipse cx={100} cy={188} rx={88} ry={17} className="fill-black/8 dark:fill-black/35" />
          {Array.from({ length: DEPTH }, (_, i) => <circle key={i} cx={100} cy={96 + DEPTH - i} r={R} fill="none" strokeWidth={WIDTH} style={{ stroke: 'color-mix(in srgb, var(--sunken) 78%, #000)' }} />)}
          <circle cx={100} cy={96} r={R} fill="none" strokeWidth={WIDTH} className="stroke-sunken" />
          <circle cx={100} cy={96} r={R + WIDTH / 2 - 1} fill="none" stroke="#fff" strokeOpacity={0.35} strokeWidth={1.5} />
          <text x={100} y={106} textAnchor="middle" className="fill-muted text-[1.75rem] font-semibold">0</text>
        </svg>
        <p className="text-sm text-muted max-sm:text-center">{empty}</p>
      </div>
    );
  }
  const solid = parts.filter((p) => p.value > 0), cut = solid.length > 1 ? 3 : 0;
  let from = 0;
  const arcs = solid.map((p) => { const long = (p.value / total) * ROUND, a = { ...p, long: Math.max(1.5, long - cut), from: from + cut / 2 }; from += long; return a; });
  const cur = arcs.find((a) => a.label === at) ?? null;
  const ring = (a: (typeof arcs)[number], key: React.Key, extra?: React.SVGProps<SVGCircleElement>) => (
    <circle key={key} cx={100} cy={96} r={R} fill="none" strokeWidth={WIDTH} strokeDasharray={`${a.long} ${ROUND - a.long}`} strokeDashoffset={-a.from} transform="rotate(-90 100 96)" {...extra} />
  );
  return (
    <div className={cn('@container px-4 py-4 sm:px-5', className)}>
      <div className="flex flex-col items-center gap-x-6 gap-y-4 @sm:flex-row">
        <div className="relative w-40 shrink-0" onPointerLeave={() => setAt(null)}>
          <svg viewBox="0 0 200 212" className="w-full overflow-visible" aria-hidden="true">
            <defs>
              <mask id={mask} maskUnits="userSpaceOnUse" x={-20} y={-20} width={240} height={250}>
                <circle cx={100} cy={102} r={62} fill="none" stroke="#fff" strokeWidth={124} pathLength={1} strokeDasharray={1} transform="rotate(-90 100 102)" className="motion-safe:animate-[draw_900ms_var(--ease-standard)_backwards]" />
              </mask>
              <radialGradient id={`${mask}g`}><stop offset="0" stopColor="#000" stopOpacity=".28" /><stop offset="1" stopColor="#000" stopOpacity="0" /></radialGradient>
            </defs>
            <ellipse cx={100} cy={188} rx={92} ry={20} fill={`url(#${mask}g)`} className="print:hidden" />
            <g mask={`url(#${mask})`}>
              {arcs.map((a) => (
                <g key={a.label} style={{ transform: at === a.label ? 'translateY(-6px)' : undefined, transition: 'transform 240ms var(--ease-spring), opacity 160ms', opacity: at && at !== a.label ? 0.55 : 1 }} onPointerEnter={() => setAt(a.label)}>
                  {Array.from({ length: DEPTH }, (_, i) => ring(a, i, { transform: `translate(0 ${DEPTH - i}) rotate(-90 100 96)`, style: { stroke: `color-mix(in srgb, var(--${a.ink}) 62%, #000)` } }))}
                  {ring(a, 'face', { style: { stroke: `var(--${a.ink})` } })}
                </g>
              ))}
              <circle cx={100} cy={96} r={R + WIDTH / 2 - 1} fill="none" stroke="#fff" strokeOpacity={0.28} strokeWidth={1.5} />
            </g>
          </svg>
          <p aria-hidden="true" className="pointer-events-none absolute inset-x-0 top-[45.3%] -translate-y-1/2 text-center">
            <span className="block text-[1.75rem] leading-none font-semibold tracking-tight">{cur ? cur.value : total}</span>
            <span className="mt-1 block text-xs text-muted">{cur ? share(cur.value) : unit[total === 1 ? 0 : 1]}</span>
          </p>
        </div>
        <ul className="w-full min-w-0 flex-1 text-sm">
          {parts.map((p) => {
            const row = <><span aria-hidden="true" className="size-3 shrink-0 rounded-[3px]" style={{ background: `var(--${p.ink})` }} /><span className={cn('min-w-0 flex-1', p.value ? '' : 'text-muted')}>{p.label}</span><span className={cn('num font-semibold', p.value ? '' : 'font-normal text-muted')}>{p.value}</span><span className="num w-10 text-right text-muted">{p.value ? share(p.value) : ''}</span></>;
            const box = cn('flex items-center gap-2.5 rounded-sm px-2 py-1.5 transition-colors duration-100', at === p.label ? 'bg-sunken' : '');
            const on = { onPointerEnter: () => setAt(p.label), onPointerLeave: () => setAt(null) };
            return <li key={p.label} {...on}>{p.href && p.value ? <Link href={p.href} onFocus={() => setAt(p.label)} onBlur={() => setAt(null)} className={cn(box, 'tap min-h-11 hover:bg-sunken')}>{row}</Link> : <span className={box}>{row}</span>}</li>;
          })}
        </ul>
      </div>
    </div>
  );
}

