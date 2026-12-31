import Link from 'next/link';
import type { Metadata } from 'next';
import { read } from '@/lib/core/queries';
import { fmtDate, fmtNumber, todayInCompanyTz } from '@/lib/format';
import type { FigureCard } from '@/lib/reports';
import { Period, dayParam } from '@/components/reports/period';
import { ReportTabs, figureText } from '@/components/reports/shared';
import { Notice, PageHeader, Section } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Figures' };

export default async function FiguresPage({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const sp = await searchParams, basis = sp.basis === 'original' ? 'original' : 'latest', from = dayParam(sp.from), to = dayParam(sp.to);
  const long = from && to && Date.parse(to) - Date.parse(from) > 92 * 86400000;
  const v = await read<{ from: string; to: string; basis: string; figures: FigureCard[]; read_at: string }>('figures', { p_from: long ? null : from, p_to: to, p_basis: basis });
  const query = `?from=${v.from}&to=${v.to}&basis=${v.basis}`;
  return (
    <>
      <div><PageHeader title="Figures"><p className="mt-2 max-w-2xl text-sm text-muted">Each figure opens the records behind it. You see only records you may open. Nobody is ranked, and an empty period has no value.</p></PageHeader></div>
      <ReportTabs current="figures" /><Period from={v.from} to={v.to} basis={v.basis} today={todayInCompanyTz()} />
      {long ? <div><Notice tone="warn">Choose a period of at most three months. The last seven days are shown.</Notice></div> : null}
      <Section title={`${fmtDate(v.from)} to ${fmtDate(v.to)}`} count={v.figures.length}>
        {v.figures.map((f) => (
          <Link key={f.id} href={`/reports/figures/${f.id}${query}`} className="tap grid gap-x-6 gap-y-1 border-b border-rule px-4 py-3 text-sm hover:bg-ground sm:grid-cols-[minmax(0,1fr)_minmax(0,1.2fr)]">
            <div><p className="text-base font-semibold">{f.name}</p><p className="text-muted">{f.balance ? 'On the last day of the period' : 'Over the period'}{f.hidden ? `. ${f.hidden} records are outside your access and not counted` : ''}</p></div>
            <div className="num sm:text-right">
              {f.state === 'unavailable' ? <p className="font-semibold text-warn">Not available. <span className="font-normal">{f.note}</span></p> : f.top ? (
                f.top.length ? <>{f.top.map((r, i) => <p key={i}><span className="text-muted">{r.ref}</span> {r.title}: <span className="font-semibold">{r.num === null ? r.note ?? 'no value' : `${fmtNumber(r.num)} ${r.unit}`}</span></p>)}{f.count > f.top.length ? <p className="text-muted">and {f.count - f.top.length} more</p> : null}</> : <p>No records in this period</p>
              ) : f.values.length ? f.values.map((x) => <p key={x.unit}><span className="text-lg font-semibold">{figureText(x)}</span>{x.denominator && f.kind === 'rate' ? <span className="text-muted"> {fmtNumber(x.numerator)} of {fmtNumber(x.denominator)}</span> : null}{x.missing ? <span className="block text-muted">{x.missing} without a value</span> : null}</p>) : <p>No records in this period</p>}
            </div>
          </Link>
        ))}
      </Section>
    </>
  );
}
