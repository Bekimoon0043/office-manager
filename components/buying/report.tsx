import type { BuyingReport } from '@/lib/buying';
import { fmtDate } from '@/lib/format';
import { eventText } from '@/lib/events';
import { CaseRow, OrderRow } from '@/components/buying/shared';
import { qty } from '@/components/stock/shared';
import { Empty, Section } from '@/components/ui/display';

/** Purchases in a daily report. Amounts stay on the purchasing pages. */
export function BuyingSection({ b }: { b: BuyingReport }) {
  const line = 'flex flex-wrap items-start justify-between gap-3 border-b border-rule px-4 py-2 text-sm';
  return (
    <Section title="Purchasing" className="mb-4">
      {!b.done.length && !b.to_buy.length && !b.orders.length && !b.cases.length ? <Empty>Nothing was bought and nothing is waiting.</Empty> : null}
      {b.done.map((d, i) => <p key={`d${i}`} className={line}><span>{d.by ?? 'The system'} {eventText(d.action)}</span><span className="num text-muted">{d.ref}</span></p>)}
      {b.to_buy.map((n) => <p key={n.ref} className={line}><span>{n.item} <span className="text-muted">{Number(n.gap) > 0 ? `${qty(n.gap, n.unit)} to buy` : ''}{Number(n.late) > 0 ? `${Number(n.gap) > 0 ? ', ' : ''}${qty(n.late, n.unit)} come too late` : ''}</span></span><span className="num">Needed {fmtDate(n.needed_on)}</span></p>)}
      {b.orders.map((o) => <OrderRow key={o.id} x={{ ...o, total: null }} />)}
      {b.cases.map((c) => <CaseRow key={c.id} x={{ ...c, amount: null }} />)}
    </Section>
  );
}
