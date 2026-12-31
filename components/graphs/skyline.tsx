import * as React from 'react';
import Link from 'next/link';
import { cn } from '@/lib/utils';
import { Badge } from '@/components/ui/display';
import { LinkPending } from '@/components/link-pending';
import { Reveal } from '@/components/motion/reveal';
import { Tilt } from '@/components/motion/tilt';

export type Tower = { id: string; name: string; ref: string | null; done: number; plan: number | null; href: string; paused?: boolean };

const W = 40, D = 20, FLOOR = 13, GAP = 2, FLOORS = 10, X = 60, GROUND = 172;
const yOf = (pct: number) => GROUND - (Math.max(0, Math.min(100, pct)) / 100) * FLOORS * (FLOOR + GAP);
const pct = (v: number) => `${Math.round(v * 10) / 10}%`;
const lid = (y: number) => `${X},${y - D} ${X + W},${y} ${X},${y + D} ${X - W},${y}`;

/** One floor is ten percent. Only the height carries the value; the footprint of every tower is the same. */
export function Building({ t, className }: { t: Pick<Tower, 'done' | 'plan'>; className?: string }) {
  const done = Math.max(0, Math.min(100, t.done)), floors = Math.ceil(done / 10);
  const late = t.plan !== null && t.plan > done;
  const edge = (from: number, to: number) => `M${X - W},${yOf(from)}V${yOf(to)}L${X},${yOf(to) + D}L${X + W},${yOf(to)}V${yOf(from)}L${X},${yOf(from) + D}Z`;
  return (
    <svg viewBox="0 0 120 200" aria-hidden="true" className={cn('mx-auto block w-full max-w-36 overflow-visible', className)}>
      <ellipse cx={X + 6} cy={GROUND + 8} rx={56} ry={19} className="fill-black/10 dark:fill-black/40" />
      <polygon points={lid(GROUND)} className="fill-sunken stroke-control/60" strokeWidth={0.75} />
      {/* the whole building, still to come */}
      <path d={edge(0, 100)} className="fill-none stroke-control/70" strokeWidth={0.75} />
      <polygon points={lid(yOf(100))} className="fill-none stroke-control/70" strokeWidth={0.75} />
      <path d={`M${X},${GROUND + D}V${yOf(100) + D}`} className="stroke-control/70" strokeWidth={0.75} />
      {/* what the plan expects today and is not built */}
      {late ? <g className="settle-in" style={{ '--at': `${floors * 55 + 220}ms` } as React.CSSProperties}><path d={edge(done, t.plan!)} fill="var(--gold)" fillOpacity={0.28} /><polygon points={lid(yOf(t.plan!))} fill="var(--gold)" fillOpacity={0.35} /></g> : null}
      {Array.from({ length: floors }, (_, i) => {
        const low = i * 10, high = Math.min(done, low + 10), a = yOf(low) - (i ? GAP : 0), b = Math.min(a - 0.5, yOf(high));
        return (
          <g key={i} className="settle-in" style={{ '--at': `${i * 55}ms` } as React.CSSProperties}>
            <path d={`M${X - W},${a}V${b}L${X},${b + D}V${a + D}Z`} style={{ fill: 'color-mix(in srgb, var(--chart-1) 82%, #000)' }} />
            <path d={`M${X + W},${a}V${b}L${X},${b + D}V${a + D}Z`} style={{ fill: 'color-mix(in srgb, var(--chart-1) 60%, #000)' }} />
            <polygon points={lid(b)} style={{ fill: 'color-mix(in srgb, var(--chart-1) 72%, #fff)' }} />
            {a - b > 8 ? [0.2, 0.5, 0.8].map((k) => <path key={k} d={`M${X - W + W * k - 4},${a - 3 + D * k - 2}v-6l8,4v6zM${X + W * k - 4},${a - 3 + D - D * k + 2}v-6l8,-4v6z`} fill="#fff" fillOpacity={0.3} />) : null}
          </g>
        );
      })}
      {t.plan !== null ? <path d={`M${X - W},${yOf(t.plan)}L${X},${yOf(t.plan) + D}L${X + W},${yOf(t.plan)}`} fill="none" stroke="var(--gold)" strokeWidth={2.5} strokeLinejoin="round" /> : null}
    </svg>
  );
}

const Key = ({ box, children }: { box: string; children: React.ReactNode }) => <span className="inline-flex items-center gap-1.5"><span aria-hidden="true" className={`${box} shrink-0`} />{children}</span>;

/** The empty site: only outlines, so that nobody reads them as progress. */
export function EmptySkyline({ children }: { children: React.ReactNode }) {
  return (
    <div className="flex flex-col items-center gap-x-8 gap-y-2 px-4 py-5 sm:flex-row sm:px-5">
      <div className="flex shrink-0 items-end" aria-hidden="true">
        {['w-20', 'w-28', 'w-20'].map((w, i) => <div key={i} className={cn(w, i === 1 ? '-mx-2' : 'opacity-60')}><Building t={{ done: 0, plan: null }} /></div>)}
      </div>
      <div className="max-w-md text-sm text-muted max-sm:text-center">{children}</div>
    </div>
  );
}

/** Every project as a building. It is finished when the building is full. */
export function Skyline({ towers }: { towers: Tower[] }) {
  if (!towers.length) return null;
  return (
    <Reveal>
      <ul className="flex snap-x gap-2 overflow-x-auto px-3 pt-4 pb-2 [scrollbar-width:thin] sm:px-4">
        {towers.map((t) => {
          const gap = t.plan === null ? null : Math.round((t.plan - t.done) * 10) / 10;
          return (
            <li key={t.id} className="min-w-40 flex-1 snap-start sm:max-w-64">
              <Tilt max={7} className="relative h-full rounded-lg">
                <Link href={t.href} className="tap relative flex h-full flex-col rounded-lg px-2 pt-2 pb-3 text-center">
                  <Building t={t} />
                  <span className="mt-1 line-clamp-2 text-sm leading-snug font-semibold">{t.name}</span>
                  <span className="mt-auto block pt-1 text-sm"><span className="font-semibold">{pct(t.done)}</span> <span className="text-muted">done{t.plan !== null ? `, plan ${pct(t.plan)}` : ''}</span></span>
                  <span className="mt-1.5 block">{t.paused ? <Badge tone="danger">Paused</Badge> : gap === null ? <Badge>No plan dates</Badge> : gap > 0 ? <Badge tone="danger">Behind plan</Badge> : <Badge tone="ok">On plan</Badge>}</span>
                  <LinkPending />
                </Link>
              </Tilt>
            </li>
          );
        })}
      </ul>
      <p className="flex flex-wrap gap-x-5 gap-y-1 px-4 pb-4 text-sm text-muted sm:px-5">
        <Key box="size-3 rounded-[2px] bg-(--chart-1)">Done and accepted</Key><Key box="size-3 rounded-[2px] bg-gold/35 border-b-2 border-gold">Planned by today, not done</Key><Key box="size-3 rounded-[2px] border border-control">Still to come</Key>
      </p>
    </Reveal>
  );
}
