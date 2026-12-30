import { BUCKETS, type StockReport } from '@/lib/stock';
import { CaseRow, CountRow, DemandRow, IssueRow, qty, ServiceRow } from '@/components/stock/shared';
import { Empty, Section } from '@/components/ui/display';

/** Stock in a daily report. The figures are those of the report's own cutoff. */
export function StockSection({ s }: { s: StockReport }) {
  const line = 'flex flex-wrap items-start justify-between gap-3 border-b border-rule px-4 py-2 text-sm';
  const quiet = !s.moves.length && !s.waiting.length && !s.owed.length && !s.cases.length && !s.needs.length && !s.overdue.length && !s.counts?.length && !s.services?.length && !s.unvalued;
  return (
    <Section title="Stock" className="mb-4">
      {quiet ? <Empty>Nothing moved and nothing is waiting.</Empty> : null}
      {s.moves.map((m, i) => <p key={`m${i}`} className={line}><span>{m.item} <span className="text-muted">{m.what}{m.late ? `, ${m.late} entered late` : ''}</span></span><span className="num font-semibold">{qty(m.quantity, m.unit)}</span></p>)}
      {s.waiting.map((w, i) => <p key={`w${i}`} className={line}><span>{w.item} <span className="font-semibold text-danger">{BUCKETS[w.status].toLowerCase()}</span></span><span className="num">{qty(w.quantity, w.unit)}</span></p>)}
      {s.owed.map((o) => <p key={o.ref} className={line}><span>{o.item} <span className="text-muted">still to come from {o.supplier}, {o.ref}</span></span><span className="num">{qty(o.quantity, o.unit)}</span></p>)}
      {s.unvalued ? <p className={line}><span>Units or lots without a known cost</span><span className="num">{s.unvalued}</span></p> : null}
      {s.needs.map((d) => <DemandRow key={d.id} x={d} />)}
      {s.overdue.map((k) => <IssueRow key={k.id} x={k} />)}
      {s.cases.map((c) => <CaseRow key={c.id} x={c} />)}
      {s.services?.map((x) => <ServiceRow key={x.id} x={x} />)}
      {s.counts?.map((c) => <CountRow key={c.id} x={c} />)}
    </Section>
  );
}
