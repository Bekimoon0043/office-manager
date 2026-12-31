import Link from 'next/link';
import type { Metadata } from 'next';
import { notFound } from 'next/navigation';
import { read } from '@/lib/core/queries';
import { readableIds, readableOffice } from '@/lib/data';
import { fmtDate, fmtDateTime, fmtDay, fmtNumber } from '@/lib/format';
import { stateLabel } from '@/lib/labels';
import { FAMILIES, GROUPS, type BriefRow, type Family, type Link as Item, type Queue, type Unavailable } from '@/lib/reports';
import { ExportButton } from '@/components/reports/export-button';
import { Letterhead, PAPER } from '@/components/reports/letterhead';
import { ItemRow, Missing, QueueFacts, gapText, lost, points, when } from '@/components/reports/shared';
import { WeeksChart, type MoneyWeeks } from '@/components/reports/weeks';
import { isId } from '@/components/stock/shared';
import { Badge, Empty, Facts, Notice, PageHeader, Row, Section, StatTiles, StateBadge } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Summary' };
const LINK = 'tap print:no-underline inline-flex min-h-11 items-center text-sm font-semibold text-brand underline-offset-4 hover:underline';

type Side = { on: string; accepted: number | null; planned: number | null; baseline: number | null; reason?: string | null };
type Brief = { tec: string | null; fin: string | null; coverage: { expected: number; published: number; on_time: number; complete: number; state: string } | null; rows: BriefRow[] };
type Week = {
  project: { id: string; ref: string; name: string; stage: string; owner: string | null; division: string | null }; start: Side | null; end: Side | null; gain: number | null; gap: number | null; gap_before: number | null;
  replanned: { revision: number; at: string; reason: string | null; by: string | null; old_plan: number | null; effect: number | null } | null;
  packages: Array<{ code: string; name: string; owner: string | null; weight: number; unit: string; baseline_quantity: number; before: number | null; now: number | null; points_before: number | null; points_now: number | null }>;
  days: Array<{ on: string; report_id: string | null; state: string }>; holds: Item[]; delays: Array<{ ref: string; reason: string; action: string | null; owner: string | null; before: string | null; now: string | null }>; next: Item[];
};
type Month = {
  days: { expected: number; with_run: number; absent: string[] }; changes: Array<{ project_id: string; ref: string; name: string; division: string | null; what: string; on: string }>;
  projects: Array<{ project_id: string; ref: string; name: string; division: string | null; accepted: number | null; planned: number | null; gap: number | null; gain: number | null; reason: string | null; paused: boolean }>;
  proposals: { won: number; lost: number; withdrawn: number; pending: number } | null; figures: Array<{ metric: string; name: string; unit: string; kind: string; numerator: number | null; denominator: number | null; value: number | null }>;
};
type Stock = Item & { place: string; unit: string; accepted: number; held: number; reserved: number; free: number };
type Money = { out?: Item[] | Unavailable; in?: Item[] | Unavailable; weeks?: { currencies: MoneyWeeks[] } | Unavailable; supply?: { orders: Array<Item & { project: string | null }>; stock: Stock[] } | Unavailable; cash?: Unavailable };
type Office = { processes: Array<{ id: string; code: string; name: string; owner: string | null; queue: Queue }>; renewals: Array<Item & { deadline: string; state: string }>; unverified: Item[] };
type Paper = {
  paper: { id: string; family: Family; business_date: string; period_from: string; cutoff_at: string; edition: number; published_at: string; amendment_reason: string | null }; content: Record<string, unknown> & { produced_late?: boolean };
  project: { id: string; ref: string; name: string } | null; editions: Array<{ id: string; edition: number; at: string; reason: string | null }>; earlier: { id: string; on: string } | null; can_export: boolean;
};
const DAY: Record<string, string> = { absent: 'No run', failed: 'Not produced' };
const WHAT: Record<string, string> = { started: 'Started', finished: 'Finished', paused: 'Paused' };

function BriefView({ c }: { c: Brief }) {
  const known = new Set(GROUPS.map(([k]) => k));
  return (
    <>
      <Section title="Who decides today" className="mb-5"><Facts items={[['Technical', c.tec ?? 'Nobody is available'], ['Financial', c.fin ?? 'Nobody is available'], c.coverage ? ['Reports', `${c.coverage.published} of ${c.coverage.expected} published, ${c.coverage.complete} complete`] : null]} /></Section>
      {c.rows.length === 0 ? <Section><Empty>Nothing needs management today.</Empty></Section> : null}
      {GROUPS.map(([k, label]) => { const rows = c.rows.filter((r) => r.group === k || (k === 'other' && !known.has(r.group))); return rows.length ? (
        <Section key={k} title={label} count={rows.length} className="mb-5">{rows.map((r, i) => <ItemRow key={`${r.id}${i}`} x={r} meta={<><span className="basis-full">{r.why}</span><span><span className="font-semibold text-ink">{r.holder ?? 'Nobody is named'}</span>: {r.action}</span>{r.project ? <span className="num">{r.project}</span> : null}</>} />)}</Section>
      ) : null; })}
    </>
  );
}

async function WeekView({ c }: { c: Week }) {
  const open = await readableIds('tasks', [...c.holds, ...c.next].map((x) => x.id));
  const side = (label: string, s: Side | null): [string, string] => [label, s ? `${s.accepted === null ? 'no accepted figure' : `${fmtNumber(s.accepted)}% accepted`}, ${s.planned === null ? 'no plan figure' : `${fmtNumber(s.planned)}% planned`} on ${fmtDay(s.on)}` : 'No report to compare with'];
  return (
    <>
      <StatTiles label="Movement of the week" items={[
        { label: 'Accepted this week', value: c.gain === null ? 'Not known' : `${Number(c.gain) > 0 ? '+' : ''}${fmtNumber(c.gain)} points` },
        { label: 'Against the plan at the end of the week', value: gapText(c.gap) ?? 'Not known', tone: Number(c.gap) > 0 ? 'danger' : undefined, note: c.gap_before !== null ? `A week before: ${gapText(c.gap_before)?.toLowerCase()}` : undefined },
      ]} />
      <Section title="Movement of the week" className="mb-5">
        <Facts items={[side('Start', c.start), side('End', c.end), ['Responsible', c.project.owner ?? 'None'], ['Stage', stateLabel('project', c.project.stage).label], c.end?.reason ? ['Note', c.end.reason] : null]} />
      </Section>
      {c.replanned ? <Notice tone="warn" title={`The plan changed this week, plan ${c.replanned.revision}`}>{c.replanned.reason}. Approved {fmtDateTime(c.replanned.at)}{c.replanned.by ? ` by ${c.replanned.by}` : ''}.{c.replanned.old_plan !== null ? ` The earlier plan asked for ${fmtNumber(c.replanned.old_plan)}% on this day. ${Number(c.replanned.effect) === 0 ? 'The change moves nothing on this day.' : `${points(c.replanned.effect)} of the difference come from the new plan, not from the work.`}` : ''}</Notice> : null}
      <Section title="Work packages" count={c.packages.length} className="mb-5">
        {c.packages.length === 0 ? <Empty>No approved plan covers this week.</Empty> : c.packages.map((p) => <Row key={p.code} className="flex flex-wrap justify-between gap-x-6 gap-y-1"><div><p className="font-semibold"><span className="num font-normal text-muted">{p.code}</span> {p.name}</p><p className="text-muted">{p.owner ?? 'No owner'} · weight {fmtNumber(p.weight)}%</p></div><div className="num sm:text-right"><p className="font-semibold">{p.before === null ? '' : `${fmtNumber(p.before)} to `}{fmtNumber(p.now)} of {fmtNumber(p.baseline_quantity)} {p.unit}</p><p className="text-muted">{fmtNumber(p.points_now)} of {fmtNumber(p.weight)} points</p></div></Row>)}
      </Section>
      <Section title="Daily reports" className="mb-5">
        {c.days.map((d) => <Row key={d.on} className="flex items-center justify-between gap-3">{d.report_id ? <Link className={`${LINK} -my-3`} href={`/reports/${d.report_id}`}>{fmtDay(d.on)}</Link> : <span>{fmtDay(d.on)}</span>}{DAY[d.state] ? <Badge tone="danger">{DAY[d.state]}</Badge> : <StateBadge kind="report" state={d.state} />}</Row>)}
      </Section>
      {c.holds.length ? <Section title="What is stopped" count={c.holds.length} className="mb-5">{c.holds.map((x, i) => <ItemRow key={i} x={x} closed={!open.has(x.id)} />)}</Section> : null}
      {c.delays.length ? <Section title="Delays recorded this week" count={c.delays.length} className="mb-5">{c.delays.map((d) => <Row key={d.ref}><p><span className="num text-muted">{d.ref}</span> <span className="font-semibold">{d.reason}</span></p><p className="num text-muted">{d.before ? `${fmtDate(d.before)} to ` : 'New finish '}{fmtDate(d.now)}</p><p>{d.action ?? 'No recovery step is recorded'}{d.owner ? `, ${d.owner}` : ''}</p></Row>)}</Section> : null}
      <Section title="Due in the next seven days" count={c.next.length} className="mb-5">{c.next.length ? c.next.map((x) => <ItemRow key={x.id} x={x} closed={!open.has(x.id)} />) : <Empty>No controlled work is due.</Empty>}</Section>
    </>
  );
}

function MonthView({ c }: { c: Month }) {
  const groups = [...new Set(c.projects.map((p) => p.division ?? 'Company'))].sort();
  return (
    <>
      {c.days.absent.length ? <Notice tone="warn" title={`${c.days.with_run} of ${c.days.expected} days have reports`}>No daily run on {c.days.absent.map((d) => fmtDate(d)).join(', ')}. The figures leave these days out.</Notice> : null}
      {groups.map((g) => (
        <Section key={g} title={`Projects, ${g}`} count={c.projects.filter((p) => (p.division ?? 'Company') === g).length} className="mb-5">
          {c.projects.filter((p) => (p.division ?? 'Company') === g).map((p) => <Link key={p.project_id} href={`/projects/${p.project_id}`} className="tap flex flex-wrap justify-between gap-x-6 gap-y-1 border-b border-rule px-4 py-3 text-sm hover:bg-ground"><div><p className="num text-muted">{p.ref}</p><p className="font-semibold">{p.name}</p>{p.reason ? <p className="text-muted">{p.reason}</p> : null}</div><div className="num text-right"><p className={Number(p.gap) > 0 ? 'font-semibold text-danger' : 'font-semibold'}>{gapText(p.gap) ?? 'No comparison'}</p><p className="text-muted">{p.accepted === null ? 'No accepted figure' : `${fmtNumber(p.accepted)}% accepted`}{p.planned === null ? '' : `, ${fmtNumber(p.planned)}% planned`}</p>{p.gain !== null ? <p className="text-muted">{fmtNumber(p.gain)} points this month</p> : null}{p.paused ? <Badge tone="warn">Paused</Badge> : null}</div></Link>)}
        </Section>
      ))}
      {c.projects.length === 0 ? <Section className="mb-5"><Empty>No project was in execution this month.</Empty></Section> : null}
      {c.changes.length ? <Section title="Started, finished, paused" count={c.changes.length} className="mb-5">{c.changes.map((x, i) => <Row key={i}><span className="font-semibold">{WHAT[x.what] ?? x.what}</span> {fmtDate(x.on)}: <Link className="font-medium underline underline-offset-4" href={`/projects/${x.project_id}`}>{x.ref} {x.name}</Link></Row>)}</Section> : null}
      {c.proposals ? <Section title="Proposals" className="mb-5"><Facts items={[['Won', String(c.proposals.won)], ['Lost', String(c.proposals.lost)], ['Withdrawn', String(c.proposals.withdrawn)], ['Still open', String(c.proposals.pending)]]} /></Section> : null}
      <Section title="Figures of the month" count={c.figures.length} className="mb-5">{c.figures.map((f, i) => <Link key={i} href={`/reports/figures/${f.metric}`} className="tap flex min-h-11 flex-wrap items-center justify-between gap-3 border-b border-rule px-4 py-2 text-sm hover:bg-ground"><span>{f.name}</span><span className="num font-semibold">{f.value === null ? 'No value' : `${fmtNumber(f.value)}${f.unit === '%' ? '%' : ` ${f.unit}`}`}{f.kind === 'rate' && f.denominator ? <span className="font-normal text-muted"> ({fmtNumber(f.numerator)} of {fmtNumber(f.denominator)})</span> : null}</span></Link>)}</Section>
    </>
  );
}

function MoneyView({ c }: { c: Money }) {
  const aside = ['com_security', 'com_offer'], all = !c.in || lost(c.in) ? [] : c.in, held = all.filter((r) => r.type === 'com_security'), offers = all.filter((r) => r.type === 'com_offer');
  const Part = ({ title, x }: { title: string; x: Item[] | Unavailable }) => lost(x) ? <Section title={title} className="mb-5"><Missing x={x} /></Section> : <Section title={title} count={x.length} className="mb-5">{x.length ? x.map((r) => <ItemRow key={`${r.type}${r.id}`} x={r} />) : <Empty>Nothing is open.</Empty>}</Section>;
  return (
    <>
      {c.cash ? <Notice tone="warn" title="The cash position is not available">{c.cash.reason} The amounts below come only from recorded invoices and certificates. They are not a cash forecast.</Notice> : null}
      {c.weeks ? <Section title="Due in the next 13 weeks" className="mb-5">{lost(c.weeks) ? <Missing x={c.weeks} /> : c.weeks.currencies.length ? c.weeks.currencies.map((w) => <WeeksChart key={w.currency} data={w} />) : <Empty>No recorded amount has a date in the next 13 weeks.</Empty>}</Section> : null}
      {c.in ? <Part title="Coming in" x={lost(c.in) ? c.in : c.in.filter((r) => !aside.includes(r.type))} /> : null}{offers.length ? <Part title="Offered to the client, no answer yet" x={offers} /> : null}{held.length ? <Part title="Guarantees and retention, not income" x={held} /> : null}{c.out ? <Part title="Going out" x={c.out} /> : null}
      {c.supply ? lost(c.supply) ? <Section title="Deliveries and stock" className="mb-5"><Missing x={c.supply} /></Section> : (
        <>
          <Section title="Orders not delivered" count={c.supply.orders.length} className="mb-5">{c.supply.orders.length ? c.supply.orders.map((o) => <ItemRow key={o.id} x={o} meta={<><span>With {o.holder}</span>{o.project ? <span>{o.project}</span> : null}</>} />) : <Empty>Every order is delivered.</Empty>}</Section>
          <Section title="Stock that is held or reserved" count={c.supply.stock.length} className="mb-5">{c.supply.stock.length ? c.supply.stock.map((s, i) => <ItemRow key={i} x={s} meta={<><span>{s.place}</span><span className="num">{fmtNumber(s.accepted)} usable, {fmtNumber(s.reserved)} reserved, {fmtNumber(s.held)} held</span></>} right={<span className={`num ${s.free < 0 ? 'font-semibold text-danger' : ''}`}>{fmtNumber(s.free)} {s.unit} free</span>} />) : <Empty>No stock is held or reserved.</Empty>}</Section>
        </>
      ) : null}
    </>
  );
}

async function OfficeView({ c }: { c: Office }) {
  const open = new Set(await readableOffice(c.processes.flatMap((p) => p.queue.items ?? [])));
  return (
    <>
      {c.processes.map((p) => <Section key={p.id} title={p.name} count={p.queue.closing} className="mb-5">
        <Row className="text-muted">{p.owner ? `Owner: ${p.owner}` : 'This process has no owner.'}</Row>
        {p.queue.closing + p.queue.opening + p.queue.new + p.queue.inbound === 0 ? null : <details><summary className="tap flex min-h-11 cursor-pointer items-center border-b border-rule px-4 text-sm font-semibold text-brand">Movement of the day</summary><QueueFacts q={p.queue} /></details>}
        {p.queue.items?.length ? p.queue.items.map((t) => <ItemRow key={t.task_id} closed={t.type === 'office_case' && !open.has(t.task_id)} x={{ type: t.type ?? 'task', id: t.task_id, ref: t.ref, title: t.title, holder: t.owner ?? 'nobody', due_at: t.due_at, late: t.overdue }} meta={<><span>With {t.owner ?? 'nobody'}</span><span className="num">open since {fmtDate(t.since)}</span></>} />) : <Empty>No open case.</Empty>}
      </Section>)}
      <Section title="Renewals" count={c.renewals.length} className="mb-5">{c.renewals.length ? c.renewals.map((r) => <ItemRow key={r.id} x={r} meta={<><span>With {r.holder ?? 'nobody'}</span><span className="num">deadline {fmtDate(r.deadline)}</span></>} right={<span className={r.late ? 'num font-semibold text-danger' : 'num text-muted'}>Next check {when(r.due_at)}</span>} />) : <Empty>No renewal is in work.</Empty>}</Section>
      {c.unverified.length ? <Section title="Dates nobody verified" count={c.unverified.length} className="mb-5">{c.unverified.map((r) => <ItemRow key={r.id} x={r} />)}</Section> : null}
    </>
  );
}

export default async function PaperPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const p = isId(id) ? await read<Paper | null>('get_paper', { p_id: id }) : null;
  if (!p) notFound();
  const x = p.paper, c = p.content, range = x.period_from !== x.business_date, latest = p.editions[p.editions.length - 1];
  return (
    <>
      <Letterhead from={x.period_from} on={x.business_date} about={p.project?.name} />
      <div>
        <PageHeader back={{ href: '/reports?view=papers', label: 'All summaries' }} kicker={range ? `${fmtDate(x.period_from)} to ${fmtDate(x.business_date)}` : fmtDay(x.business_date)} title={p.project ? `${FAMILIES[x.family]}, ${p.project.name}` : FAMILIES[x.family]}
          actions={<span className="flex flex-wrap items-center gap-3 print:hidden">{p.earlier ? <Link className={LINK} href={`/reports/papers/${p.earlier.id}`}>Earlier</Link> : null}{p.can_export ? <ExportButton base={{ kind: 'paper', id: x.id }} /> : null}</span>} />
        <p className="num -mt-2 mb-5 text-sm text-muted">Closed {fmtDateTime(x.cutoff_at)}, published {fmtDateTime(x.published_at)}, edition {x.edition}{latest.edition > x.edition ? <>. <Link className="font-semibold text-brand underline underline-offset-4" href={`/reports/papers/${latest.id}`}>Open the current edition</Link></> : null}</p>
        {x.amendment_reason ? <Notice tone="info" title={`Edition ${x.edition} replaces edition ${x.edition - 1}`}>{x.amendment_reason} {p.editions.filter((e) => e.edition === x.edition - 1).map((e) => <Link key={e.id} className="font-medium underline underline-offset-4" href={`/reports/papers/${e.id}`}>Open the earlier edition</Link>)}</Notice> : null}
        {c.produced_late ? <Notice tone="warn" title="Produced after its time">Balances and open items show the state at publication, not at the close of the day.</Notice> : null}
      </div>
      <div className={PAPER}>
      {x.family === 'R04' ? <BriefView c={c as unknown as Brief} /> : x.family === 'R05' ? <WeekView c={c as unknown as Week} /> : x.family === 'R05M' ? <MonthView c={c as unknown as Month} /> : x.family === 'R06' ? <MoneyView c={c as Money} /> : <OfficeView c={c as unknown as Office} />}
      </div>
    </>
  );
}
