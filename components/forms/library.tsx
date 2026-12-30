'use client';

import * as React from 'react';
import Link from 'next/link';
import { FileDown, PenLine, Search } from 'lucide-react';
import { cn } from '@/lib/utils';
import { fieldLabel } from '@/lib/forms/guide';
import { LinkPending } from '@/components/link-pending';
import { Tilt } from '@/components/motion/tilt';
import { Empty } from '@/components/ui/display';
import { Input } from '@/components/ui/form';

export type LibraryForm = { id: string; title: string; grp: string; mode: string; open: string | null; fields: string[]; used: number };

const WORDS: Record<string, string> = { native: 'Has its own screen', system: 'Written by the platform', disabled: 'Optional function' };

/** The sheet of a form, drawn from its own fields: a line for each answer. */
function Sheet({ f }: { f: LibraryForm }) {
  const lines = Math.min(8, f.fields.length);
  return (
    <span aria-hidden="true" className="tilt-lift relative block h-24 w-18 shrink-0 rounded-[4px] bg-white p-1.5 shadow-[0_0_0_1px_rgb(5_30_16/.12),3px_4px_0_-1px_#dfe6e0,3px_4px_0_0_rgb(5_30_16/.14),6px_8px_0_-1px_#cfd9d1,6px_8px_0_0_rgb(5_30_16/.14),10px_14px_18px_-6px_rgb(5_30_16/.35)]">
      <span className="num block text-[0.625rem] leading-none font-bold text-[#0b4a26]">{f.id}</span>
      <span className="mt-1 block h-[3px] w-4/5 rounded-full bg-[#a67c52]" />
      <span className="mt-1.5 grid gap-[3px]">{Array.from({ length: lines }, (_, i) => <span key={i} className="grid grid-cols-[2fr_3fr] gap-[2px]"><span className="h-[5px] bg-[#e4efe8]" /><span className="h-[5px] border border-[#d5ddd6]" /></span>)}</span>
    </span>
  );
}

/** Every form of the company, found by its code, its name or any question on it. */
export function FormLibrary({ forms, start }: { forms: LibraryForm[]; start: string }) {
  const [q, setQ] = React.useState(start);
  const [group, setGroup] = React.useState<string | null>(null);
  const words = React.useDeferredValue(q).trim().toLowerCase().split(/\s+/).filter(Boolean);
  const hits = forms.filter((f) => { const text = `${f.id} ${f.title} ${f.grp} ${f.fields.join(' ')}`.toLowerCase(); return words.every((w) => text.includes(w)); });
  const groups = [...new Set(forms.map((f) => f.grp))], shown = group ? hits.filter((f) => f.grp === group) : hits;
  // the question that matched is shown when neither the code nor the name explains the hit
  const why = (f: LibraryForm) => words.length && !words.every((w) => `${f.id} ${f.title}`.toLowerCase().includes(w)) ? f.fields.filter((x) => words.some((w) => x.toLowerCase().includes(w))).slice(0, 2) : [];
  return (
    <>
      <div className="mb-4 max-w-2xl">
        <label htmlFor="q" className="sr-only">Find a form by code, name or a question on it</label>
        <div className="relative"><Search aria-hidden="true" className="pointer-events-none absolute top-1/2 left-3 size-5 -translate-y-1/2 text-muted" /><Input id="q" type="search" value={q} onChange={(e) => setQ(e.target.value)} placeholder="Code, name or question, for example C02 or serial number" className="pl-10!" /></div>
      </div>
      <div role="group" aria-label="Group" className="mb-2 flex gap-2 overflow-x-auto pb-2 [scrollbar-width:thin] sm:flex-wrap">
        {[null, ...groups].map((g) => {
          const n = g ? hits.filter((f) => f.grp === g).length : hits.length;
          return <button key={g ?? 'all'} type="button" aria-pressed={group === g} disabled={!n && group !== g} onClick={() => setGroup(g)} className={cn('shrink-0 rounded-full border px-3.5 text-sm font-medium whitespace-nowrap transition-colors duration-100 disabled:opacity-45 pointer-fine:min-h-9', group === g ? 'border-brand bg-brand text-on-brand' : 'border-rule bg-paper hover:border-control')}>{g ?? 'All groups'} <span className="num opacity-80">{n}</span></button>;
        })}
      </div>
      <p role="status" className="mb-4 text-sm text-muted">{shown.length} of {forms.length} forms</p>
      {shown.length === 0 ? <div className="card rounded-lg"><Empty>No form matches. Try another word or choose All groups.</Empty></div> : groups.filter((g) => shown.some((f) => f.grp === g)).map((g) => (
        <section key={g} aria-label={g} className="mb-7">
          <div className="mb-2 flex flex-wrap items-center justify-between gap-x-4"><h2 className="text-base">{g}</h2><a href={`/forms/word?group=${encodeURIComponent(g)}`} className="tap inline-flex min-h-11 items-center gap-1.5 text-sm font-semibold text-brand hover:underline"><FileDown className="size-4" aria-hidden="true" />Group in Word</a></div>
          <ul className="grid grid-cols-[repeat(auto-fill,minmax(min(100%,19rem),1fr))] gap-3">
            {shown.filter((f) => f.grp === g).map((f) => (
              <li key={f.id} className="[content-visibility:auto] [contain-intrinsic-size:auto_8.5rem]">
                <Tilt className="card relative flex h-full gap-5 rounded-lg p-4">
                  <Sheet f={f} />
                  <div className="flex min-w-0 flex-1 flex-col">
                    <h3 className="text-[0.9375rem] leading-snug"><Link href={`/forms/${f.id}/template`} className="after:absolute after:inset-0 after:rounded-lg">{f.title}<LinkPending /></Link></h3>
                    <p className="mt-0.5 text-xs text-muted">{f.fields.length} questions{WORDS[f.mode] ? ` · ${WORDS[f.mode]}` : ''}{f.used ? ` · ${f.used} filled in` : ''}</p>
                    {why(f).length ? <p className="mt-1 text-xs">Asks for: <span className="font-semibold">{why(f).map(fieldLabel).join(', ')}</span></p> : null}
                    <p className="relative z-10 mt-auto -mb-2 flex flex-wrap gap-x-4 text-sm font-semibold text-brand">
                      {f.open ? <Link href={f.open} className="tap inline-flex min-h-11 items-center gap-1.5 hover:underline"><PenLine className="size-4" aria-hidden="true" />{f.mode === 'native' ? 'Open' : 'Fill in'}<span className="sr-only">: {f.title}</span></Link> : null}
                      <a href={`/forms/word?id=${f.id}`} className="tap inline-flex min-h-11 items-center gap-1.5 hover:underline"><FileDown className="size-4" aria-hidden="true" />Word<span className="sr-only">: {f.title}</span></a>
                    </p>
                  </div>
                </Tilt>
              </li>
            ))}
          </ul>
        </section>
      ))}
    </>
  );
}
