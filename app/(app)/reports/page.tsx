import Link from 'next/link';
import type { Metadata } from 'next';
import { getMe, read } from '@/lib/session';
import { peopleNames } from '@/lib/data';
import { createClient } from '@/lib/supabase/server';
import { fmtDate, fmtDateTime, fmtDay, fmtNumber } from '@/lib/format';
import { CASE_TYPES, FAMILIES, INCLUSION, type DayState, type Queue, type ReportLine, type ReportsHome } from '@/lib/reports';
import { ReportTabs, gapText } from '@/components/reports/shared';
import { cn } from '@/lib/utils';
import { PlanBar } from '@/components/charts';
import { Donut } from '@/components/graphs/donut';
import { ChartCard, Columns } from '@/components/graphs/parts';
import { Expandable } from '@/components/motion/expandable';
import { Hero, HeroFigures, type HeroFigure } from '@/components/projects/hero';
import { Badge, Empty, Facts, Notice, PageHeader, Row, RowLink, Section, StateBadge } from '@/components/ui/display';
import { Button } from '@/components/ui/button';

export const metadata: Metadata = { title: 'Reports' };
type Corrections = {
  disputes: Array<{ id: string; ref: string; fact: string; was: string; now: string; state: string; raised_by: string; reviewer: string | null; due_at: string | null; report_date: string; subject: string | null; mine: boolean }>;
  amendments: Array<{ report_id: string; edition: number; subject: string | null; title: string | null; report_date: string; at: string; reason: string | null }>;
  unreconciled: Array<{ id: string; name: string; queue: Queue }>;
};

const LINK = 'tap inline-flex min-h-11 items-center font-semibold text-brand underline-offset-4 hover:underline';

function Days({ days, current }: { days: DayState[]; current: string }) {
  return (
    <nav aria-label="Days" className="mb-5 flex gap-2 overflow-x-auto pb-1 [scrollbar-width:thin]">
      {days.map((d) => (
        <Link key={d.on} href={`/reports?date=${d.on}`} scroll={false} aria-current={d.on === current ? 'date' : undefined}
          className={cn('tap flex min-h-14 shrink-0 flex-col justify-center rounded-lg border px-3 py-1 text-sm transition-colors duration-100', d.on === current ? 'border-brand bg-brand text-on-brand' : 'border-rule bg-paper hover:border-control', d.on !== current && (d.state === 'absent' || d.state === 'gaps') && 'border-danger')}>
          <span className="whitespace-nowrap font-semibold">{fmtDay(d.on)}</span>
          <span className="num whitespace-nowrap text-xs">{d.state === 'absent' ? 'No run' : d.state === 'open' || d.state === 'running' ? 'Not closed' : d.expected !== null ? `${d.published} of ${d.expected}` : d.state === 'gaps' ? 'Incomplete' : d.state === 'unknown' ? 'Not checked' : 'Published'}</span>
        </Link>
      ))}
    </nav>
  );
}

/** A project of the day: how far it is in the row, the rest in place, the report one tap away. */
function ProjectRow({ r }: { r: ReportLine }) {
  const accepted = r.accepted === null ? null : Number(r.accepted), planned = r.planned === null ? null : Number(r.planned);
  const gap = accepted !== null && planned !== null ? planned - accepted : null;
  return (
    <Expandable
      emphasis={r.mine_to_review}
      aside={<Link href={`/reports/${r.id}`} aria-label={`Open the report of ${r.title ?? 'this project'}`} className={LINK}>{r.mine_to_review ? 'Review' : 'Open'}</Link>}
      summary={
        <span className="grid gap-x-6 gap-y-2 md:grid-cols-[minmax(0,1fr)_13rem]">
          <span className="min-w-0">
            <span className="num block text-xs text-muted">{r.ref}</span>
            <span className="block font-semibold">{r.title ?? 'Report'}</span>
            <span className="mt-1.5 flex flex-wrap items-center gap-1.5">{r.produced ? <StateBadge kind="report" state={r.status} /> : <Badge tone="danger">Not produced</Badge>}{r.disputed ? <Badge tone="warn">Disputed</Badge> : null}</span>
          </span>
          {accepted !== null ? <span className="block self-center text-sm"><PlanBar accepted={accepted} planned={planned} /><span className="num mt-2 block"><span className="font-semibold">{fmtNumber(accepted)}%</span> <span className="text-muted">accepted{gap !== null ? `, ${gapText(gap)?.toLowerCase()}` : ''}</span></span></span> : null}
        </span>
      }
    >
      <Facts className="px-0! py-0!" items={[
        ['Planned', planned !== null ? `${fmtNumber(planned)}%` : null],
        ['Missing', r.missing?.length ? <span key="m" className="font-semibold text-danger">{r.missing.join(', ')}</span> : null],
        ['Review', r.reviewed_at ? `Reviewed ${fmtDateTime(r.reviewed_at)}` : `Reviewer: ${r.reviewer ?? 'none assigned'}`],
        ['Edition', r.edition > 1 ? `Amended, edition ${r.edition}` : 'Original'],
      ]} />
      <Link href={`/reports/${r.id}`} className={LINK}>Read the daily report</Link>
    </Expandable>
  );
}

function ReportRow({ r }: { r: ReportLine }) {
  const gap = r.accepted !== null && r.planned !== null ? Number(r.planned) - Number(r.accepted) : null;
  return (
    <RowLink
      href={`/reports/${r.id}`} refText={[r.scope === 'case' ? CASE_TYPES[r.case_type ?? ''] : null, r.ref].filter(Boolean).join(' · ')} title={r.title ?? 'Report'} emphasis={r.mine_to_review}
      meta={
        <>
          {r.accepted !== null ? <span className="num">{fmtNumber(r.accepted)}% accepted{gap !== null ? `, ${gapText(gap)?.toLowerCase()}` : ''}</span> : null}
          {r.scope === 'case' && r.next ? <span>{r.next.text}{r.next.holder ? `, ${r.next.holder}` : ''}{r.next.due_at ? <span className={r.late ? 'num font-semibold text-danger' : 'num'}> by {fmtDate(r.next.due_at)}</span> : null}</span> : null}
          {r.inclusion && INCLUSION[r.inclusion] ? <span>{INCLUSION[r.inclusion]}</span> : null}
          {r.missing?.length ? <span className="font-semibold text-danger">Missing: {r.missing.join(', ').toLowerCase()}</span> : null}
          {r.edition > 1 ? <span>Amended, edition {r.edition}</span> : null}
          {r.scope !== 'case' ? <span>{r.reviewed_at ? `Reviewed ${fmtDateTime(r.reviewed_at)}` : `Reviewer: ${r.reviewer ?? 'none assigned'}`}</span> : null}
        </>
      }
      right={<>{r.produced ? <StateBadge kind="report" state={r.status} /> : <Badge tone="danger">Not produced</Badge>}{r.disputed ? <Badge tone="warn">Disputed</Badge> : null}</>}
    />
  );
}

export default async function ReportsPage({ searchParams }: { searchParams: Promise<{ view?: string; date?: string }> }) {
  const sp = await searchParams;
  const view = sp.view === 'logs' || sp.view === 'papers' || sp.view === 'fixes' ? sp.view : 'daily';
  const date = sp.date && /^\d{4}-\d{2}-\d{2}$/.test(sp.date) ? sp.date : null;
  const header = (
    <PageHeader title="Reports" actions={<Button asChild variant="primary"><Link href="/reports/log">Daily log</Link></Button>} />
  );
  if (view === 'logs') return <>{header}<ReportTabs current="logs" /><Logs /></>;
  if (view === 'fixes') return <>{header}<ReportTabs current="fixes" /><Fixes /></>;
  const h = await read<ReportsHome>('reports_home', { p_date: date });
  if (view === 'papers') {
    const groups = [...new Set(h.papers.map((p) => p.on))];
    return (
      <>
        {header}<ReportTabs current="papers" />
        {groups.length === 0 ? <Section><Empty>No summary is available to you yet. Daily summaries follow the reports of the day. The weekly review follows on Friday evening.</Empty></Section> : groups.map((on) => (
          <Section key={on} title={fmtDay(on)} className="mb-5">
            {h.papers.filter((p) => p.on === on).map((p) => (
              <RowLink key={p.id} href={`/reports/papers/${p.id}`} title={`${FAMILIES[p.family]}${p.project ? `, ${p.project_name}` : ''}`} refText={p.project}
                meta={<>{p.from !== p.on ? <span className="num">{fmtDate(p.from)} to {fmtDate(p.on)}</span> : null}{p.rows !== null ? <span className="num">{p.rows} {p.rows === 1 ? 'item needs' : 'items need'} somebody</span> : null}{gapText(p.gap) ? <span className="num">{gapText(p.gap)}</span> : null}{p.edition > 1 ? <span>Amended, edition {p.edition}</span> : null}</>} />
            ))}
          </Section>
        ))}
      </>
    );
  }
  const day = h.days.find((d) => d.on === h.date);
  const papers = h.papers.filter((p) => p.on === h.date && p.family !== 'R05' && p.family !== 'R05M');
  const review = h.reports.filter((r) => r.mine_to_review);
  const gapsOf = h.reports.filter((r) => r.missing?.length || r.status === 'update_missing').length, disputed = h.reports.filter((r) => r.disputed).length;
  const figures: HeroFigure[] = [
    ...(day && day.expected !== null && day.complete !== null ? [
      { label: 'Published', value: `${day.published} of ${day.expected}`, tone: Number(day.published) < Number(day.expected) ? 'danger' : undefined } as HeroFigure,
      { label: 'On time', value: `${day.on_time} of ${day.expected}` }, { label: 'Complete', value: `${day.complete} of ${day.expected}` },
    ] : []),
    ...(gapsOf ? [{ label: 'Something missing', value: gapsOf, tone: 'danger' } as HeroFigure] : []),
    ...(disputed ? [{ label: 'Disputed', value: disputed, tone: 'warn' } as HeroFigure] : []),
  ];
  const counted = h.days.filter((d) => d.expected !== null && d.complete !== null).sort((a, b) => a.on.localeCompare(b.on)).slice(-14);
  // every report in one group only, the most serious first
  const place = (r: ReportLine) => (!r.produced ? 'none' : r.missing?.length || r.status === 'update_missing' ? 'gap' : r.disputed ? 'disputed' : r.reviewed_at ? 'reviewed' : 'open');
  const states = ([['none', 'Not produced', 'danger'], ['gap', 'Something missing', 'warn'], ['disputed', 'Disputed', 'chart-4'], ['open', 'To be reviewed', 'chart-rest'], ['reviewed', 'Reviewed', 'ok']] as const).map(([k, label, ink]) => ({ label, ink, value: h.reports.filter((r) => place(r) === k).length }));
  const group = (scope: string) => h.reports.filter((r) => r.scope === scope);
  return (
    <>
      <Hero
        kicker={`Reports of ${fmtDay(h.date)}`} title={review.length ? `${review.length} ${review.length === 1 ? 'report waits' : 'reports wait'} for your review` : 'Reports'}
        meta={<span className="max-w-2xl">Every day closes at 18:00. Each project, each company process and each open case gets one report. A missing update is shown, never filled in.</span>}
        state={<>{review.length ? <Button asChild><Link href={`/reports/${review[0].id}`}>Review {review[0].title ?? 'the first report'}</Link></Button> : null}<Button asChild variant={review.length ? 'secondary' : 'primary'}><Link href="/reports/log">Daily log</Link></Button></>}
      >
        <HeroFigures label="Reports of this day" items={figures} />
      </Hero>
      <ReportTabs current="daily" /><Days days={h.days} current={h.date} />
      {day?.state === 'absent' ? <div><Notice tone="danger" title="Daily run absent">No reports were produced for {fmtDate(h.date)}. This is a failure of the service, not a quiet day. The platform operator and management are told.</Notice></div> : null}
      {day?.state === 'gaps' ? <div><Notice tone="danger" title="Some reports are missing">{day.expected !== null ? `${day.published} of ${day.expected} reports were published.` : 'Not every report of this day could be published.'} The others stay available.</Notice></div> : null}
      {papers.length || h.can.runs ? <p className="mb-3 flex flex-wrap gap-x-5 text-sm">{papers.map((p) => <Link key={p.id} className={LINK} href={`/reports/papers/${p.id}`}>{FAMILIES[p.family]}</Link>)}{h.can.runs ? <Link className={LINK} href="/reports/service">Report service</Link> : null}</p> : null}
      {counted.length > 1 || h.reports.length > 1 ? (
        <div className="mb-5 grid gap-5 lg:grid-cols-2">
          {h.reports.length > 1 ? <ChartCard title="Reports of this day"><Donut unit={['report', 'reports']} parts={states} /></ChartCard> : null}
          {counted.length > 1 ? <ChartCard title="Complete reports, day by day" note="The frame is what was due."><Columns unit={['report', 'reports']} few={7} items={counted.map((d) => ({ key: d.on, label: String(Number(d.on.slice(8))), name: fmtDay(d.on), value: Number(d.complete ?? 0), of: Number(d.expected), href: `/reports?date=${d.on}` }))} /></ChartCard> : null}
        </div>
      ) : null}
      {h.reports.length === 0 ? <Section><Empty>{day?.state === 'open' ? `This day closes at ${fmtDateTime(h.cutoff_at)}. Its reports follow within minutes.` : day?.state === 'absent' ? 'There is nothing to show for this day.' : 'No report of this day is open to you.'}</Empty></Section> : null}
      {([['project', 'Projects'], ['process', 'Company processes'], ['case', 'Open cases']] as const).map(([k, label]) => group(k).length ? <Section key={k} title={label} count={group(k).length} className="mb-5">{group(k).map((r) => k === 'project' ? <ProjectRow key={r.id} r={r} /> : <ReportRow key={r.id} r={r} />)}</Section> : null)}
    </>
  );
}

async function Fixes() {
  const c = await read<Corrections>('report_corrections_page');
  return (
    <>
      <Section title="Disputed facts" count={c.disputes.length} className="mb-5">
        {c.disputes.length === 0 ? <Empty>Nobody has reported a mistake. Open a daily report and choose &ldquo;Report a mistake&rdquo;.</Empty> : c.disputes.map((k) => (
          <RowLink key={k.id} href={`/reports/corrections/${k.id}`} emphasis={k.mine} refText={`${k.ref} · ${k.subject ?? ''} · ${fmtDay(k.report_date)}`} title={k.fact} meta={<><span>{k.was} &rarr; {k.now}</span><span>{k.reviewer ? `Decided by ${k.reviewer}` : 'No reviewer is named'}</span></>} right={<StateBadge kind="report_fix" state={k.state} />} />
        ))}
      </Section>
      {c.unreconciled.length ? <Section title="Counts that do not agree" count={c.unreconciled.length} className="mb-5">{c.unreconciled.map((u) => <Row key={u.id}><span className="font-semibold">{u.name}</span>: the movements give {u.queue.calculated} open cases, the records show {u.queue.closing}.</Row>)}</Section> : null}
      <Section title="Amended reports" count={c.amendments.length}>
        {c.amendments.length === 0 ? <Empty>No report was amended.</Empty> : c.amendments.map((a) => <RowLink key={`${a.report_id}${a.edition}`} href={`/reports/${a.report_id}?edition=${a.edition}`} refText={`${a.subject ?? 'Process'} · ${fmtDay(a.report_date)}`} title={a.title ?? 'Report'} meta={<><span>{a.reason}</span><span className="num">{fmtDateTime(a.at)}</span></>} right={<span className="num text-muted">Edition {a.edition}</span>} />)}
      </Section>
    </>
  );
}

type LogRow = { id: string; ref: string; project_id: string | null; process_id: string | null; report_date: string; author_id: string; state: string; is_late: boolean; no_activity: boolean; work_done: string | null };
async function Logs() {
  await getMe();
  const supabase = await createClient(), names = await peopleNames();
  const [{ data: logs }, { data: projects }, { data: processes }] = await Promise.all([
    supabase.from('daily_logs').select('id, ref, project_id, process_id, report_date, author_id, state, is_late, no_activity, work_done, received_at').order('received_at', { ascending: false }).limit(80),
    supabase.from('projects').select('id, ref, name'), supabase.from('processes').select('id, name'),
  ]);
  const scope = new Map<string, string>([...(projects ?? []).map((p) => [p.id as string, `${p.ref ?? ''} ${p.name}`.trim()] as [string, string]), ...(processes ?? []).map((p) => [p.id as string, p.name as string] as [string, string])]);
  const rows = (logs ?? []) as LogRow[];
  return (
    <Section title="Logs" count={rows.length}>
      {rows.length === 0 ? <Empty>No daily log is visible to you yet.</Empty> : rows.map((l) => (
        <RowLink key={l.id} href={`/reports/logs/${l.id}`} refText={`${l.ref} · ${fmtDay(l.report_date)}`} title={scope.get((l.project_id ?? l.process_id) as string) ?? 'Log'}
          meta={<><span>{names.get(l.author_id) ?? 'Author'}</span><span className="line-clamp-1">{l.no_activity ? 'No activity confirmed' : l.work_done}</span></>}
          right={<><StateBadge kind="log" state={l.state} />{l.is_late ? <Badge tone="warn">Late</Badge> : null}</>} />
      ))}
    </Section>
  );
}
