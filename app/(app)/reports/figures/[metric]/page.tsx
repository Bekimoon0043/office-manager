import Link from 'next/link';
import type { Metadata } from 'next';
import { notFound } from 'next/navigation';
import { read } from '@/lib/core/queries';
import { fmtDate, fmtDateTime, fmtNumber, todayInCompanyTz } from '@/lib/format';
import type { FigureDetail } from '@/lib/reports';
import { ExportButton } from '@/components/reports/export-button';
import { FigureHistory } from '@/components/reports/history';
import { Period, dayParam } from '@/components/reports/period';
import { ItemRow, figureText, when } from '@/components/reports/shared';
import { Empty, Facts, Notice, PageHeader, Section, StateBadge } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Figure' };

export default async function FigurePage({ params, searchParams }: { params: Promise<{ metric: string }>; searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const { metric } = await params, sp = await searchParams;
  if (!/^K\d{2}$/.test(metric)) notFound();
  const from = dayParam(sp.from), to = dayParam(sp.to), long = from && to && Date.parse(to) - Date.parse(from) > 92 * 86400000;
  const v = await read<FigureDetail | null>('get_figure', { p_metric: metric, p_from: long ? null : from, p_to: to, p_basis: sp.basis === 'original' ? 'original' : 'latest' });
  if (!v) notFound();
  const d = v.definition, f = v.figure, rows = f.rows.slice(0, 200);
  return (
    <>
      <div><PageHeader kicker={d.id} title={d.name} actions={<><Link className="tap inline-flex min-h-11 items-center text-sm font-semibold text-brand underline-offset-4 hover:underline" href={`/reports/figures?from=${v.from}&to=${v.to}&basis=${v.basis}`}>All figures</Link>{v.can_export ? <ExportButton base={{ kind: 'figure', metric: d.id, from: v.from, to: v.to, basis: v.basis }} /> : null}</>} /></div>
      <Period from={v.from} to={v.to} basis={v.basis} today={todayInCompanyTz()} />
      {long ? <div><Notice tone="warn">Choose a period of at most three months. The last seven days are shown.</Notice></div> : null}
      <Section title={`${fmtDate(v.from)} to ${fmtDate(v.to)}`} className="mb-5">
        {f.state === 'unavailable' ? <div className="px-4 pt-4"><Notice tone="warn" title="Not available">{f.note}</Notice></div> : f.values.length ? <div className="flex flex-wrap gap-x-10 gap-y-4 border-b border-rule px-4 py-4">{f.values.map((x) => <div key={x.unit}><p className="num text-3xl leading-tight font-semibold tracking-tight">{figureText(x)}</p>{x.denominator ? <p className="num mt-2 text-sm text-muted">{d.kind === 'rate' ? `${fmtNumber(x.numerator)} of ${fmtNumber(x.denominator)}` : d.kind === 'mean' ? `average of ${fmtNumber(x.denominator)}` : ''}</p> : null}{x.missing ? <p className="num text-sm text-muted">{x.missing} without a value, not counted</p> : null}</div>)}</div> : <p className="border-b border-rule px-4 py-4 text-sm">{d.kind === 'each' && f.rows.length ? 'This figure is read for each record. It is never added up.' : 'No records in this period, so there is no value.'}</p>}
        <Facts items={[['How it is counted', d.calculation], ['Source', d.source], ['Not included', d.guard], ['Responsible', d.owner], ['Definition', `Version ${d.version}`], ['Records', v.basis === 'original' ? `As recorded each day, ${f.days ?? 0} days` : `As corrected until ${fmtDateTime(v.read_at)}`], f.hidden ? ['Outside your access', `${f.hidden} records, not counted here`] : null]} />
      </Section>
      {v.history && v.history.filter((h) => h.value !== null).length > 1 ? <Section title="Last 30 days, as recorded" className="mb-5"><FigureHistory points={v.history} unit={d.unit} rate={d.kind === 'rate'} /></Section> : null}
      <Section title="Records" count={f.rows.length}>
        {rows.length === 0 ? <Empty>No record is behind this figure in the period.</Empty> : rows.map((r, i) => <ItemRow key={i} x={{ type: r.kind, id: r.id, ref: r.ref, title: r.title }} meta={<>{r.note ? <span>{r.note}</span> : null}{r.at ? <span className="num">{when(r.at)}</span> : null}</>} right={<><StateBadge kind="figure_row" state={r.state} />{r.num !== null && !(d.kind === 'count' || d.kind === 'rate') ? <span className="num font-semibold">{fmtNumber(r.num)} {r.unit}</span> : null}</>} />)}
        {f.rows.length > rows.length ? <p className="px-4 py-3 text-sm text-muted">The first 200 records are listed. Choose a shorter period to see the others.</p> : null}
      </Section>
    </>
  );
}
