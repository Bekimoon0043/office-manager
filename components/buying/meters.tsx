import type { ReactNode } from 'react';
import { cn } from '@/lib/utils';

export type Meter = { label: string; value: number; text: ReactNode; tone?: 'brand' | 'ok' | 'gold' | 'danger' };
const FILL = { brand: 'bg-brand', ok: 'bg-ok', gold: 'bg-gold', danger: 'bg-danger' };
const share = (v: number, whole: number) => Math.max(0, Math.min(100, (v / whole) * 100));

/**
 * Amounts measured against one whole of the same unit or currency. The figures stand in the text;
 * the bars only show the proportion. An amount above the whole fills its bar in red.
 */
export function Meters({ whole, items, className }: { whole: number; items: Array<Meter | null | false | undefined>; className?: string }) {
  const rows = items.filter((x): x is Meter => Boolean(x));
  if (!(whole > 0) || !rows.length) return null;
  return (
    <ul className={cn('grid gap-3 border-b border-rule px-4 py-4 sm:px-5', className)}>
      {rows.map((r) => (
        <li key={r.label} className="text-sm">
          <p className="flex flex-wrap items-baseline justify-between gap-x-3"><span className="text-muted">{r.label}</span><span className="num font-semibold">{r.text}</span></p>
          <span aria-hidden="true" className="mt-1.5 block h-2 overflow-hidden rounded-full bg-sunken">
            <span className={cn('block h-full bar-in rounded-full', FILL[r.value > whole ? 'danger' : r.tone ?? 'brand'])} style={{ width: `${share(r.value, whole)}%` }} />
          </span>
        </li>
      ))}
    </ul>
  );
}

/** A small bar in a list row, beside the words that say the same. */
export function RowBar({ value, whole, tone = 'brand' }: { value: number; whole: number; tone?: Meter['tone'] }) {
  if (!(whole > 0)) return null;
  return (
    <span aria-hidden="true" className="block h-1.5 w-24 self-center overflow-hidden rounded-full bg-sunken print:hidden">
      <span className={cn('block h-full bar-in rounded-full', FILL[value > whole ? 'danger' : tone ?? 'brand'])} style={{ width: `${share(value, whole)}%` }} />
    </span>
  );
}
