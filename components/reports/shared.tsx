import Link from 'next/link';
import type { ReactNode } from 'react';
import { fmtDate, fmtDateTime, fmtNumber } from '@/lib/format';
import { subjectHref } from '@/lib/labels';
import { type Evidence, type EvidenceRow, type FigureValue, type Link as Item, type Queue, type ReviewBrief, type Unavailable } from '@/lib/reports';
import { money } from '@/components/buying/shared';
import { Badge, Empty, Facts, Notice, Row, RowLink, Section, StateBadge, Tabs } from '@/components/ui/display';

export const REPORT_TABS = [
  { key: 'daily', label: 'Daily', href: '/reports' }, { key: 'papers', label: 'Summaries', href: '/reports?view=papers' }, { key: 'figures', label: 'Figures', href: '/reports/figures' },
  { key: 'fixes', label: 'Corrections', href: '/reports?view=fixes' }, { key: 'logs', label: 'Site and office logs', href: '/reports?view=logs' },
];
export const ReportTabs = ({ current }: { current: string }) => <Tabs current={current} tabs={REPORT_TABS} />;

export const hours = (minutes: number | string | null | undefined) => `${fmtNumber(Number(minutes ?? 0) / 60, 1)} h`;
export const points = (n: number | string | null | undefined) => `${fmtNumber(Math.abs(Number(n ?? 0)), 2)} ${Math.abs(Number(n ?? 0)) === 1 ? 'point' : 'points'}`;
export const gapText = (gap: number | string | null | undefined) => gap === null || gap === undefined ? null : Number(gap) === 0 ? 'On plan' : `${points(gap)} ${Number(gap) > 0 ? 'behind plan' : 'ahead of plan'}`;
export const figureText = (v: FigureValue) => v.value === null ? 'No value' : v.unit === '%' ? `${fmtNumber(v.value)}%` : /^[A-Z]{3}$/.test(v.unit) ? money(v.value, v.unit) : `${fmtNumber(v.value)} ${v.unit}`;

/** A date without a time is a calendar day; anything longer carries its hour. */
export const when = (v: string | null | undefined) => !v ? null : v.length === 10 || /T21:00:00/.test(v) ? fmtDate(v) : fmtDateTime(v);

/** One line that opens its record. A record type without a page stays plain text. */
export function ItemRow({ x, meta, right, closed }: { x: Item; closed?: boolean; meta?: ReactNode; right?: ReactNode }) {
  const href = closed ? null : subjectHref(x.type, x.id);
  const body = {
    refText: x.ref, title: x.title ?? x.ref ?? '', meta: meta ?? <>{x.why ? <span>{x.why}</span> : null}{x.holder ? <span>With {x.holder}</span> : null}</>,
    right: right ?? <>{x.amount !== null && x.amount !== undefined ? <span className="num font-semibold">{money(x.amount, x.currency)}</span> : null}{x.due_at ? <span className={x.late ? 'num font-semibold text-danger' : 'num text-muted'}>{x.late ? 'Was due' : 'Due'} {when(x.due_at)}</span> : null}</>,
  };
  return <RowLink href={href} emphasis={Boolean(x.late)} {...body} />;
}

export function Missing({ x }: { x: Unavailable }) {
  return <Notice tone="warn" title="Source unavailable">{x.reason ?? 'This part could not be read. No amount is shown in its place.'}{x.last_good ? ` Last complete on ${fmtDate(x.last_good)}.` : ''}</Notice>;
}
export const lost = (x: unknown): x is Unavailable => typeof x === 'object' && x !== null && 'unavailable' in x;

export function QueueFacts({ q }: { q: Queue }) {
  return (
    <>
      <Facts items={[['Open at the start', String(q.opening)], ['New', String(q.new)], q.reopened ? ['Reopened', String(q.reopened)] : null, q.inbound ? ['Moved in', String(q.inbound)] : null, ['Closed', String(q.closed)], q.declined ? ['Declined', String(q.declined)] : null, q.cancelled ? ['Cancelled', String(q.cancelled)] : null, q.outbound ? ['Moved out', String(q.outbound)] : null, ['Open at the end', String(q.closing)]]} />
      {q.reconciled === false ? <Row className="font-semibold text-danger">The movements give {q.calculated} open cases, the records show {q.closing}. The process owner checks the difference.</Row> : null}
    </>
  );
}

export function ReviewRow({ x, showPerson }: { x: ReviewBrief; showPerson?: boolean }) {
  return <RowLink href={`/results/reviews/${x.id}`} emphasis={x.recheck || (!showPerson && x.state === 'shared' && !x.responded_at)} refText={x.ref} title={`${showPerson ? `${x.person}, ` : ''}${fmtDate(x.from)} to ${fmtDate(x.to)}`}
    meta={<>{showPerson ? null : <span>With {x.manager}</span>}{x.open_challenges ? <span className="font-semibold text-warn">{x.open_challenges} open {x.open_challenges === 1 ? 'challenge' : 'challenges'}</span> : null}{x.recheck ? <span className="font-semibold text-danger">Evidence changed</span> : null}</>}
    right={<><StateBadge kind="review" state={x.state} />{x.state === 'shared' && x.respond_by && !x.responded_at ? <span className="num text-muted">Answer by {fmtDate(x.respond_by)}</span> : null}</>} />;
}

/** The evidence of one person: two separate rates, every record behind them and what is still open. */
export function EvidenceView({ e, act }: { e: Evidence; act?: (row: EvidenceRow) => ReactNode }) {
  const t = e.totals;
  const Rate = ({ label, value, n, d, none, children }: { label: string; value: number | null; n: number; d: number; none: string; children?: ReactNode }) => (
    <div className="border-b border-rule px-4 py-4 sm:border-r sm:last:border-r-0">
      <p className="text-sm text-muted">{label}</p>
      {value === null ? <p className="mt-1 text-lg font-semibold">{none}</p> : <p className="num mt-1 text-3xl leading-tight font-semibold tracking-tight">{fmtNumber(value)}%<span className="ml-2 text-sm font-normal text-muted">{n} of {d}</span></p>}
      <p className="mt-2 text-sm text-muted">{children}</p>
    </div>
  );
  return (
    <>
      <Section title="Two separate figures" className="mb-6">
        <div className="grid sm:grid-cols-2">
          <Rate label="Delivered on time" value={t.on_time_pct} n={t.on_time} d={t.eligible} none="No work was due">{t.provisional ? 'Provisional: a disputed record is not decided yet. ' : ''}{t.late} late, {t.missing} not delivered.</Rate>
          <Rate label="Accepted at the first review" value={t.first_pass_pct} n={t.accepted_first} d={t.reviewed} none="No first review yet">{t.waiting_review} still waiting for the reviewer, not counted.</Rate>
        </div>
        <Facts items={[['Work due', String(t.due)], ['Not counted', t.excluded ? `${t.excluded}, with a reason below` : null], ['Disputed', t.unresolved ? String(t.unresolved) : null], ['Overdue from before', e.carried ? `${e.carried}, shown apart` : null], ['Confirmed blocked time', Number(t.blocked_minutes) ? hours(t.blocked_minutes) : null], ['Holds not checked yet', t.holds_waiting ? String(t.holds_waiting) : null],
          ['Decisions made', e.decisions.count ? `${e.decisions.count}, ${fmtNumber(e.decisions.hours, 1)} working hours on average` : null], ['Decisions waiting', e.decisions.waiting ? String(e.decisions.waiting) : null], ['Work reviewed for others', e.reviews_done.count ? `${e.reviews_done.count}, ${fmtNumber(e.reviews_done.hours, 1)} working hours on average` : null], ['Roles in this period', e.roles.join(', ') || null]]} />
      </Section>
      <Section title="Every record" count={e.rows.length} className="mb-6">
        {e.rows.length === 0 ? <Empty>No controlled work was due in this period. Reminders, messages and clicks are never counted.</Empty> : e.rows.map((r) => (
          <Row key={r.task_id}>
            <div className="flex flex-wrap items-center gap-2"><StateBadge kind="result" state={r.class} />{r.first_review ? <StateBadge kind="result" state={r.first_review} /> : null}{r.carried ? <Badge tone="warn">From an earlier period</Badge> : null}</div>
            <p className="mt-1"><Link className="font-semibold underline-offset-4 hover:underline" href={`/tasks/${r.task_id}`}><span className="num font-normal text-muted">{r.ref}</span> {r.title}</Link></p>
            <p className="num text-muted">Due {fmtDateTime(r.due_at)}{r.submitted_at ? ` · delivered ${fmtDateTime(r.submitted_at)}` : ' · not delivered'}{Date.parse(r.original_due_at) !== Date.parse(r.due_at) ? ` · first due ${fmtDateTime(r.original_due_at)}` : ''}</p>
            {r.why ? <p>{r.why}</p> : null}
            {r.review_note ? <p>Reviewer: {r.review_note}</p> : null}
            <details className="mt-1"><summary className="tap inline-flex min-h-11 cursor-pointer items-center font-semibold text-brand">Times and holds</summary>
              <Facts items={[['Held from', fmtDateTime(r.held_from)], ['Working time until delivery', hours(r.work_minutes)], ['Confirmed blocked time', hours(r.blocked_minutes)], r.review_minutes !== null ? ['Waited for the reviewer', `${hours(r.review_minutes)}${r.decided_at ? '' : ', still waiting'}${r.reviewer ? `, ${r.reviewer}` : ''}`] : null, r.holders.length > 1 ? ['Who held it', r.holders.map((h) => `${h.person} from ${fmtDateTime(h.from)}`).join(', ')] : null]} />
              {r.due_changes.map((d, i) => <p key={i} className="px-4 py-1">Due time changed {fmtDateTime(d.at)} by {d.by}: {d.from ? `${fmtDateTime(d.from)} to ` : ''}{fmtDateTime(d.to)}{d.reason ? `. ${d.reason}` : ''}{d.after_due ? '. This was after the earlier due time.' : ''}</p>)}
              {r.holds.map((h) => <p key={h.id} className="px-4 py-1">Hold: {h.impact}, {fmtDateTime(h.from)} to {h.to ? fmtDateTime(h.to) : 'now'}. {h.state === 'confirmed' ? `Confirmed by ${h.checked_by}.` : h.state === 'refused' ? `Not confirmed by ${h.checked_by}.` : 'Not checked yet, so it does not count.'}</p>)}
            </details>
            {act?.(r)}
          </Row>
        ))}
      </Section>
    </>
  );
}
