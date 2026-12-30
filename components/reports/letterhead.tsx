import { Emblem } from '@/components/brand';
import { fmtDate } from '@/lib/format';

/** Only on paper: whose report this is, for which day and which project. */
export function Letterhead({ from, on, about }: { from?: string; on: string; about?: string | null }) {
  return (
    <div className="mb-4 hidden items-center gap-3 border-b border-ink pb-3 print:flex">
      <Emblem className="w-10" />
      <p className="font-brand text-lg leading-none font-semibold tracking-[0.08em] text-ink">LUXURY CON</p>
      <p className="ml-auto text-right text-sm font-semibold"><span className="num block">{from && from !== on ? `${fmtDate(from)} to ` : ''}{fmtDate(on)}</span>{about ? <span className="block">{about}</span> : null}</p>
    </div>
  );
}

/** On paper, a section that holds nothing but the shared Empty line takes one line instead of a box. */
export const PAPER = [
  'print:[&_section:has(>div>.max-w-prose:last-child)]:flex print:[&_section:has(>div>.max-w-prose:last-child)]:items-center',
  'print:[&_section:has(>div>.max-w-prose:last-child)>div]:min-h-0 print:[&_section:has(>div>.max-w-prose:last-child)>div]:border-b-0',
  'print:[&_section:has(>div>.max-w-prose:last-child)>div]:py-1.5 print:[&_section>div:has(>.max-w-prose:last-child)>span]:hidden',
].join(' ');
