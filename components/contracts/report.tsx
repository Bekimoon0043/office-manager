import { INSTRUCTIONS, type ContractsReport } from '@/lib/contracts';
import { fmtDate, fmtDateTime } from '@/lib/format';
import { Empty, Section, StateBadge } from '@/components/ui/display';

/** Contract matters in a daily report. Each event is counted once and no amount is shown. */
export function ContractsSection({ r }: { r: ContractsReport }) {
  const line = 'flex flex-wrap items-start justify-between gap-3 border-b border-rule px-4 py-2 text-sm';
  const quiet = !r.open_events && !r.recorded.length && !r.deadlines.length && !r.notices.length && !r.work.length;
  return (
    <Section title="Contract" className="mb-4">
      {quiet ? <Empty>No instruction, delay or contract deadline is open.</Empty> : <p className={line}><span className="num">{r.open_events} open {r.open_events === 1 ? 'event' : 'events'}, {r.open_parts} open {r.open_parts === 1 ? 'part' : 'parts'}</span></p>}
      {r.recorded.map((e) => <p key={e.ref} className={line}><span><span className="font-semibold">{e.title}</span> <span className="text-muted">{e.person}, {e.location}. {INSTRUCTIONS[e.instruction]}. Recorded by {e.by}</span></span><span className="num text-muted">{e.ref}</span></p>)}
      {r.deadlines.map((k) => <p key={k.id} className={line}><span>{k.title}</span><span className={k.missed ? 'num font-semibold text-danger' : 'num'}>{k.due_at ? `By ${fmtDateTime(k.due_at)}` : k.earliest_at ? `Could end ${fmtDateTime(k.earliest_at)}, start not confirmed` : 'No starting time yet'}</span></p>)}
      {r.notices.map((n) => <p key={n.ref} className={line}><span>{n.title}{n.waiting ? <span className="text-muted"> {n.waiting} without checked proof</span> : null}</span><StateBadge kind="com_notice" state={n.state} /></p>)}
      {r.work.map((t) => <p key={t.id} className={line}><span>{t.scope} <span className="font-semibold">Only in {t.location}</span></span><span className="num text-muted">Until {fmtDate(t.expires_on)}</span></p>)}
    </Section>
  );
}
