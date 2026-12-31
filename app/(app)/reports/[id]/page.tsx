import Link from 'next/link';
import { notFound } from 'next/navigation';
import { read } from '@/lib/core/queries';
import { fmtDateTime, fmtDay, fmtNumber } from '@/lib/format';
import type { BuyingReport } from '@/lib/buying';
import type { ContractsReport } from '@/lib/contracts';
import type { StockReport } from '@/lib/stock';
import { readableIds, readableOffice } from '@/lib/data';
import { openRequestHrefs } from '@/lib/decisions';
import { eventText } from '@/lib/events';
import { CASE_TYPES, INCLUSION, type NextAction, type Queue } from '@/lib/reports';
import { Action } from '@/components/action';
import type { Explanation } from '@/lib/assist';
import { ReportExplanation } from '@/components/assist/explanation';
import { ExportButton } from '@/components/reports/export-button';
import { Letterhead, PAPER } from '@/components/reports/letterhead';
import { ItemRow, Missing, QueueFacts, lost, when } from '@/components/reports/shared';
import { Expandable } from '@/components/motion/expandable';
import { Hero, HeroFigures, HeroProgress, StepCard, type HeroFigure } from '@/components/projects/hero';
import { Meter } from '@/components/projects/parts';
import { BuyingSection } from '@/components/buying/report';
import { ContractsSection } from '@/components/contracts/report';
import { StockSection } from '@/components/stock/report';
import { stateLabel, subjectHref } from '@/lib/labels';
import { Badge, Empty, Facts, Notice, ProgressFigure, Row, RowLink, Section, Split, StateBadge } from '@/components/ui/display';
import { Table, Td, Th, Tr } from '@/components/ui/table';

export const metadata = { title: 'Daily report' };

type TaskLine = { task_id: string; ref: string; title: string; owner?: string | null; due_at?: string | null; state?: string; reason?: string; impact?: string; next_action_holder?: string | null; since?: string; next_check_at?: string; submitted_at?: string; reviewer?: string | null };
type LogLine = { log_id: string; ref: string; type: string; author: string | null; state: string; received_at: string; no_activity: boolean; work_done: string | null; crew_total: number | null; issues: string | null; tomorrow: string | null };
type Content = {
  scope: { project_id?: string; process_id?: string; ref?: string; code?: string; name: string; stage?: string; paused?: boolean; owner: string | null };
  progress?: {
    status: string; accepted_pct?: number; reason?: string; planned_pct: number | null; variance_points: number | null; baseline_revision: number | null;
    last_verified_update_at: string | null;
    packages: Array<{ code: string; name: string; weight: number; unit: string | null; baseline_quantity: number | null; accepted_quantity: number; fraction: number | null; state: string }>;
  };
  backlog?: Queue;
  oldest_unresolved?: TaskLine | null;
  logs: LogLine[];
  input_status: string;
  work?: { open: number; new: number; closed: number; overdue: TaskLine[]; blocked: TaskLine[]; in_review: TaskLine[] };
  overdue?: TaskLine[];
  blocked?: TaskLine[];
  decisions?: Array<{ request_id: string; ref: string; title: string; waiting_since: string; waiting_on: string | null }>;
  evidence_gaps?: Array<{ class_code: string; label: string }>;
  tomorrow?: TaskLine[];
  stock?: StockReport;
  buying?: BuyingReport;
  contracts?: ContractsReport;
  phases?: Array<{ from: string; to: string; at: string; by: string | null }>;
  pause?: { reason: string | null; review_on: string | null } | null;
  purchases?: Array<{ type: string; id: string; ref: string; title: string }>;
  corrections?: Array<{ ref: string; fact: string; was: string; now: string; effective_on: string; source: string; decided_by: string }>;
  produced_late?: boolean;
  // one open case
  state?: string; opened_at?: string; closed?: boolean; next?: NextAction; late?: boolean | null; missing?: string[]; waiting_for?: string | null;
  dates?: Array<{ label: string; on?: string | null; at?: string | null }>;
  closure?: Array<{ label: string; done: boolean }>;
  lines?: Array<{ ref: string; item: string; quantity: number; unit: string; needed_on: string; state: string; project: string | null }>;
  activity?: Array<{ action: string; ref: string | null; by: string | null; at: string }>;
};
type ReportDetail = {
  report: {
    id: string; scope_type: string; project_id: string | null; process_id: string | null; business_date: string; produced: boolean;
    current_edition: number; input_status: string | null; reviewer_name: string | null; reviewed_by_name: string | null; reviewed_at: string | null;
    failure: string | null; scope_name: string | null; case_type: string | null; case_id: string | null; inclusion: string | null; owner_name: string | null; published_at: string | null; on_time: boolean | null;
    projects: Array<{ id: string; ref: string; name: string }>;
  };
  corrections: Array<{ id: string; ref: string; fact: string; was: string; now: string; state: string; reviewer: string | null }>;
  neighbours: { before: string | null; after: string | null };
  edition: { edition: number; kind: string; generated_at: string; cutoff_at: string; input_status: string; missing_inputs: string[]; content: Content; amendment_reason: string | null; changed_fields: Array<{ field: string; was: string | null; now: string | null }> | null } | null;
  editions: Array<{ edition: number; kind: string; generated_at: string; input_status: string; amendment_reason: string | null }>;
  can: { review: boolean; dispute: boolean; export: boolean };
};

const show = (v: string | null) => v && ['complete', 'pending_review', 'update_missing', 'no_activity_confirmed', 'not_required', 'unavailable'].includes(v) ? stateLabel('report', v).label.toLowerCase() : v ?? 'nothing';
const NAV = 'tap px-1 print:hidden inline-flex min-h-11 items-center text-sm font-semibold text-brand underline-offset-4 hover:underline';

function TaskRows({ rows, empty, meta, open }: { rows: TaskLine[]; open: Set<string>; empty: string; meta: (t: TaskLine) => React.ReactNode }) {
  if (!rows.length) return <Empty>{empty}</Empty>;
  return <>{rows.map((t) => <RowLink key={t.task_id} href={open.has(t.task_id) ? `/tasks/${t.task_id}` : null} refText={t.ref} title={t.title} meta={meta(t)} />)}</>;
}

export default async function ReportPage({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ edition?: string }> }) {
  const { id } = await params;
  const sp = await searchParams;
  const edition = sp.edition && /^\d+$/.test(sp.edition) ? Number(sp.edition) : null;
  const data = await read<ReportDetail | null>('get_report', { p_id: id, p_edition: edition });
  if (!data) notFound();
  const { report: r, edition: e } = data;
  const c = e?.content;
  const overdue = c?.work?.overdue ?? c?.overdue ?? [];
  const blocked = c?.work?.blocked ?? c?.blocked ?? [];
  const open = await readableIds('tasks', [...overdue, ...blocked, ...(c?.work?.in_review ?? []), ...(c?.tomorrow ?? []), ...(c?.backlog?.items ?? [])].map((t) => t.task_id));
  for (const id of await readableOffice(c?.backlog?.items)) open.add(id);

  const decideAt = c?.decisions?.length ? await openRequestHrefs() : (x: string) => `/approvals/${x}`;
  // a report nobody opened the explanation of offers it with the other actions; an opened one is a section below
  const words = e && c ? await read<Explanation | null>('report_explanation', { p_report: r.id, p_edition: e.edition }) : null;
  const offer = words && !words.texts && !['withheld', 'withdrawn'].includes(words.state) ? words : null;

  const badge = r.produced ? <StateBadge kind="report" state={e?.input_status ?? r.input_status} /> : <Badge tone="danger">Not produced</Badge>;
  const actions = <span className="flex flex-wrap items-center gap-2">{data.neighbours.before ? <Link className={NAV} href={`/reports/${data.neighbours.before}`}>Earlier</Link> : null}{data.neighbours.after ? <Link className={NAV} href={`/reports/${data.neighbours.after}`}>Later</Link> : null}{e && data.can.dispute && e.edition === r.current_edition ? <Action label="Report a mistake" operation="report.dispute" base={{ report_id: r.id, edition: e.edition }} description="The published report stays as it is. Another person checks the source. If you are right, a new edition names the difference." submitLabel="Send" fields={[{ name: 'fact', label: 'Which fact is wrong', required: true }, { name: 'published_value', label: 'What the report says', required: true }, { name: 'corrected_value', label: 'What is correct', required: true }, { name: 'effective_on', label: 'Day the fact belongs to', type: 'date', defaultValue: r.business_date }, { name: 'reason', label: 'How you know', type: 'textarea', required: true }, { name: 'document_file', label: 'Proof', type: 'files', register: { target: 'document_id', fixedClass: r.project_id ? 'FILE.A36' : 'FILE.C06', project_id: r.project_id, single: true } }]} /> : null}{offer ? <Action label="Explain this report" operation="assist.show" base={{ explanation_id: offer.id }} /> : null}{e && data.can.export ? <ExportButton base={{ kind: 'report', id: r.id, edition: e.edition }} /> : null}</span>;
  const count = (label: string, n: number, id?: string, tone?: HeroFigure['tone']): HeroFigure => ({ label, value: n, href: id && n ? `#${id}` : undefined, tone: n ? tone : undefined });
  const figures: HeroFigure[] = c && r.scope_type !== 'case' ? [
    count('Overdue', overdue.length, 'overdue', 'danger'), count('Blocked', blocked.length, 'blocked', 'warn'),
    ...(c.decisions ? [count('Decisions waiting', c.decisions.length, 'decisions')] : []),
    ...(c.work ? [count('In review', c.work.in_review.length, 'review'), count('Open tasks', c.work.open), count('Closed today', c.work.closed)] : []),
  ].filter((f, _, all) => Number(f.value) > 0 || all.some((x) => Number(x.value) > 0)) : [];

  return (
    <>
      <Letterhead on={r.business_date} about={r.scope_name} />
      {/* on paper the head stays a plain heading under the letterhead */}
      <div className="mb-6 hidden print:block">
        <p className="num mb-1.5 text-[0.8125rem] font-medium text-muted">{`Daily report · ${fmtDay(r.business_date)}`}</p>
        <p className="max-w-4xl text-[1.625rem] leading-tight font-semibold tracking-[-0.022em] break-words">{r.scope_name ?? 'Report'}</p>
        <div className="mt-2 flex flex-wrap items-center gap-2">{badge}</div>
      </div>
      <Hero
        className="print:hidden" under={Boolean(r.produced && c)}
        back={{ href: `/reports?date=${r.business_date}`, label: 'Reports' }}
        kicker={`Daily report · ${fmtDay(r.business_date)}`}
        title={r.scope_name ?? 'Report'}
        meta={c?.scope.owner ? <span>Owner: {c.scope.owner}</span> : null}
        state={badge}
        figure={c?.progress ? (
          <HeroProgress
            label={`Accepted progress on ${fmtDay(r.business_date)}`} accepted={c.progress.status === 'ok' ? Number(c.progress.accepted_pct) : null}
            planned={c.progress.status === 'ok' ? c.progress.planned_pct : null} reason={c.progress.reason}
          />
        ) : null}
        actions={actions}
      >
        {figures.length ? <HeroFigures label="This day in figures" items={figures} /> : null}
      </Hero>

      {!r.produced || !e || !c ? (
        <><div className="mb-5 sm:hidden print:hidden">{actions}</div>
        <Notice tone="danger" title="This report could not be produced">
          The platform operator restores it. Management sees this gap in the brief.
        </Notice>
        </>
      ) : (
        <>
          <StepCard
            idle={Boolean(r.reviewed_at)}
            text={data.can.review ? 'Read this report, then mark it as reviewed.' : r.reviewed_at ? `Reviewed by ${r.reviewed_by_name ?? 'the reviewer'} on ${fmtDateTime(r.reviewed_at)}.` : `Waiting for review by ${r.reviewer_name ?? 'a reviewer. None is assigned'}.`}
            mine={data.can.review}
          >
            {data.can.review ? (
              <span className="contents print:hidden"><Action label="Mark as reviewed" operation="report.review" base={{ report_id: r.id }} variant="primary" fields={[{ name: 'note', label: 'Note', type: 'textarea', help: 'Optional. What you will follow up.' }]} /></span>
            ) : null}
          </StepCard>
          <div className="mb-5 sm:hidden print:hidden">{actions}</div>
          {e.input_status === 'update_missing' && c.missing?.length ? <Notice tone="danger" title="This case is incomplete">Missing: {c.missing.join(', ').toLowerCase()}.</Notice> : e.input_status === 'unavailable' ? <Notice tone="danger" title="A source could not be read">The part concerned is marked below. Nothing was filled in for it.</Notice> : e.input_status === 'update_missing' ? (
            <Notice tone="danger" title="Site update missing">
              No daily log was received for this day before the cutoff. The figures below come from recorded work only. A log entered later is added as a dated amendment.
            </Notice>
          ) : null}
          {e.kind === 'amendment' ? (
            <Notice tone="info" title={`Amended edition ${e.edition}`}>
              {e.amendment_reason}.
              {e.changed_fields?.length ? <ul className="my-1">{e.changed_fields.map((x, i) => <li key={i}>{x.field}: {show(x.was)} &rarr; <span className="font-semibold">{show(x.now)}</span></li>)}</ul> : null}
              <Link className="font-medium underline underline-offset-4" href={`/reports/${r.id}?edition=1`}>Open the original</Link>
            </Notice>
          ) : data.editions.length > 1 && e.edition < r.current_edition ? (
            <Notice tone="warn" title="You are reading the original edition">
              This report was amended later. <Link className="font-medium underline underline-offset-4" href={`/reports/${r.id}`}>Open the latest edition</Link>
            </Notice>
          ) : null}

          <Split className={`print:[&>aside]:mt-5 ${PAPER}`} side={<>
          {c.work ? (
            <Section title="Work">
              <Facts items={[['Open', String(c.work.open)], ['New today', String(c.work.new)], ['Closed today', String(c.work.closed)], ['In review', String(c.work.in_review.length)]]} />
            </Section>
          ) : null}

          {c.evidence_gaps?.length ? (
            <Section title="Records missing for the next gate" count={c.evidence_gaps.length}>
              <ul>{c.evidence_gaps.map((g) => <Row as="li" key={g.class_code}><span className="num text-muted">{g.class_code.replace('FILE.', '')}</span> {g.label}</Row>)}</ul>
            </Section>
          ) : null}
          <Section title="Editions" count={data.editions.length}>
            {data.editions.map((ed) => (
              <RowLink
                key={ed.edition} href={`/reports/${r.id}?edition=${ed.edition}`}
                title={ed.kind === 'original' ? 'Original' : `Amendment ${ed.edition}`}
                meta={<><span className="num">{fmtDateTime(ed.generated_at)}</span>{ed.amendment_reason ? <span>{ed.amendment_reason}</span> : null}</>}
                right={<StateBadge kind="report" state={ed.input_status} />}
                emphasis={ed.edition === e.edition}
              />
            ))}
            <p className="px-4 py-2 text-sm text-muted">Figures are as recorded at the cutoff, <span className="num">{fmtDateTime(e.cutoff_at)}</span>. An edition is never rewritten.{r.on_time === false ? ` First published ${fmtDateTime(r.published_at)}, after the target.` : ''}</p>
          </Section>
          </>}>
          {offer ? null : <div className="empty:hidden [&>*]:mb-0 print:[&_button]:hidden"><ReportExplanation reportId={r.id} edition={e.edition} /></div>}
          {data.corrections.filter((k) => k.state === 'open').map((k) => <Notice key={k.id} tone="warn" title="A fact in this report is disputed"><Link className="font-medium underline underline-offset-4" href={`/reports/corrections/${k.id}`}>{k.ref}</Link> {k.fact}: {k.was} or {k.now}. {k.reviewer ? `${k.reviewer} decides.` : 'No reviewer is named yet.'}</Notice>)}
          {c.corrections?.length ? <Section title="Corrected facts" count={c.corrections.length}>{c.corrections.map((k) => <Row key={k.ref}><span className="num text-muted">{k.ref}</span> {k.fact}: {k.was} &rarr; <span className="font-semibold">{k.now}</span>, for {fmtDay(k.effective_on)}. Source: {k.source}. Decided by {k.decided_by}.</Row>)}</Section> : null}
          {c.phases?.length ? <Section title="Stage changed this day">{c.phases.map((x, i) => <Row key={i}>{stateLabel('project', x.from).label} &rarr; <span className="font-semibold">{stateLabel('project', x.to).label}</span>, {fmtDateTime(x.at)}{x.by ? `, ${x.by}` : ''}</Row>)}</Section> : null}
          {c.pause ? <Notice tone="warn" title="This project is paused">{c.pause.reason}{c.pause.review_on ? ` Management looks at it again on ${fmtDay(c.pause.review_on)}.` : ''}</Notice> : null}

          {r.scope_type === 'case' ? (
            <>
              <Section title={CASE_TYPES[r.case_type ?? ''] ?? 'Case'}>
                {c.next ? <div className="border-b border-rule px-4 py-3"><p className="text-sm text-muted">Next</p><p className="font-semibold">{c.next.text}</p>{!c.closed ? <p className="text-sm">{c.next.holder ? `With ${c.next.holder}` : 'Nobody is named'}{c.next.due_at ? <span className={c.late ? 'num font-semibold text-danger' : 'num'}> · {when(c.next.due_at)}</span> : null}</p> : null}</div> : null}
                <Facts items={[['Record', <Link key="c" className="font-medium underline underline-offset-4" href={subjectHref(r.case_type, r.case_id) ?? '/reports'}>{c.scope.ref}</Link>], ['Owner', c.scope.owner ?? 'None'], ['Waiting for', c.waiting_for], r.inclusion && INCLUSION[r.inclusion] ? ['This day', INCLUSION[r.inclusion]] : null, ...(c.dates ?? []).map((d) => [d.label, when(d.on ?? d.at)] as [string, string | null]), r.projects.length ? ['Project', <span key="p">{r.projects.map((p) => <Link key={p.id} className="mr-3 underline" href={`/projects/${p.id}`}>{p.ref} {p.name}</Link>)}</span>] : null]} />
              </Section>
              {c.lines?.length ? <Section title="Requested items" count={c.lines.length}>{c.lines.map((l) => <Row key={l.ref} className="flex flex-wrap items-center justify-between gap-2"><span><span className="font-semibold">{l.item}</span>, <span className="num">{fmtNumber(l.quantity)} {l.unit}</span><span className="block text-muted">{l.project ?? 'Company'} · needed {fmtDay(l.needed_on)}</span></span><StateBadge kind="buy_need" state={l.state} /></Row>)}</Section> : null}
              <Section title="What happened this day" count={c.activity?.length ?? 0}>{c.activity?.length ? c.activity.map((a, i) => <Row key={i}>{a.by ?? 'The platform'} {eventText(a.action)} <span className="num text-muted">{a.ref} · {fmtDateTime(a.at)}</span></Row>) : <Empty>Nothing happened in this case on this day. It stays open with the next step above.</Empty>}</Section>
              <Section title="Needed to close it">{(c.closure ?? []).map((x) => <Row key={x.label} className="flex items-center justify-between gap-3"><span>{x.label}</span><Badge tone={x.done ? 'ok' : 'neutral'}>{x.done ? 'Done' : 'Open'}</Badge></Row>)}</Section>
            </>
          ) : null}

          {c.progress ? (
            <Section title="Progress">
              <div className="grid gap-4 border-b border-rule px-4 py-4 sm:grid-cols-2">
                <div className="hidden print:block"><ProgressFigure label={`Accepted progress on ${fmtDay(r.business_date)}`} accepted={c.progress.status === 'ok' ? Number(c.progress.accepted_pct) : null} planned={c.progress.status === 'ok' ? c.progress.planned_pct : null} /></div>
                <div className="text-sm">
                  {c.progress.status !== 'ok' ? <p className="font-semibold text-warn">{c.progress.reason}</p> : null}
                  {c.progress.variance_points !== null && c.progress.variance_points !== undefined ? (
                    <p className="num">{c.progress.variance_points >= 0 ? 'Ahead of plan by' : 'Behind plan by'} {fmtNumber(Math.abs(c.progress.variance_points), 1)} points</p>
                  ) : null}
                  <p className="text-muted">Last verified update: <span className="num">{c.progress.last_verified_update_at ? fmtDateTime(c.progress.last_verified_update_at) : 'none recorded'}</span></p>
                </div>
              </div>
              {c.progress.packages.length ? (
                <>
                <div className="print:hidden">
                  {c.progress.packages.map((w) => (
                    <Expandable key={w.code} summary={
                      <span className="grid gap-x-6 gap-y-2 text-sm sm:grid-cols-[minmax(0,1fr)_12rem]">
                        <span><span className="num text-muted">{w.code}</span> <span className="font-semibold">{w.name}</span></span>
                        <span className="flex items-center gap-3"><Meter className="h-2 flex-1" value={Number(w.fraction ?? 0) * 100} done={w.state === 'complete'} /><span className="num w-14 text-right font-semibold">{w.fraction != null ? `${fmtNumber(Number(w.fraction) * 100, 1)}%` : 'Not set'}</span></span>
                      </span>
                    }>
                      <Facts className="px-0! py-0!" items={[
                        ['Accepted', w.baseline_quantity != null ? `${fmtNumber(w.accepted_quantity, 2)} / ${fmtNumber(w.baseline_quantity, 2)} ${w.unit ?? ''}` : 'Milestone'],
                        ['Weight', `${fmtNumber(w.weight, 2)}%`], ['State', w.state === 'planned' ? 'Not released' : w.state[0].toUpperCase() + w.state.slice(1)],
                      ]} />
                    </Expandable>
                  ))}
                </div>
                <div className="hidden print:block"><Table label="Work packages" minWidth="26rem" head={<><Th>Package</Th><Th num>Weight</Th><Th num>Accepted</Th><Th num>Complete</Th></>}>
                  {c.progress.packages.map((w) => (
                    <Tr key={w.code}>
                      <Td><span className="num text-muted">{w.code}</span> {w.name}</Td>
                      <Td num>{fmtNumber(w.weight, 2)}%</Td>
                      <Td num>{w.baseline_quantity != null ? `${fmtNumber(w.accepted_quantity, 2)} / ${fmtNumber(w.baseline_quantity, 2)} ${w.unit ?? ''}` : 'Milestone'}</Td>
                      <Td num>{w.fraction != null ? `${fmtNumber(Number(w.fraction) * 100, 1)}%` : 'Not set'}</Td>
                    </Tr>
                  ))}
                </Table></div>
              </>
              ) : null}
            </Section>
          ) : null}

          {c.backlog ? (
            <Section title="Work in this process">
              <QueueFacts q={c.backlog} />
              {c.backlog.items?.map((t) => <RowLink key={t.task_id} href={open.has(t.task_id) ? subjectHref(t.type ?? 'task', t.task_id) : null} refText={t.ref} title={t.title} meta={<><span>{t.owner ?? 'No owner'}</span><span className="num">open since {fmtDay(t.since)}</span></>} right={t.due_at ? <span className={t.overdue ? 'num font-semibold text-danger' : 'num text-muted'}>Due {fmtDateTime(t.due_at)}</span> : null} />)}
            </Section>
          ) : null}
          {r.scope_type === 'case' ? null : <>{c.logs.length || overdue.length || blocked.length ? null : <Section title={c.decisions?.length ? 'Overdue and blocked work' : 'A quiet day'}><p className="px-4 py-3 text-sm sm:px-5">Nothing was overdue or blocked at the cutoff{c.decisions && !c.decisions.length ? ', and no decision was waiting' : ''}.{e.input_status === 'update_missing' ? '' : ' No log was received for this day before the cutoff.'}</p></Section>}
          {c.logs.length || overdue.length || blocked.length ? <Section title="Site and office logs" count={c.logs.length}>
            {c.logs.length === 0 ? <Empty>No log was received for this day before the cutoff.</Empty> : c.logs.map((l) => (
              <RowLink
                key={l.log_id} href={`/reports/logs/${l.log_id}`} refText={`${l.ref} · ${l.author ?? ''}`}
                title={l.no_activity ? 'No activity confirmed' : l.work_done ?? ''}
                meta={<>{l.crew_total != null ? <span className="num">{l.crew_total} people</span> : null}{l.issues ? <span>Issues: {l.issues}</span> : null}</>}
                right={<StateBadge kind="log" state={l.state} />}
              />
            ))}
          </Section> : null}

          {overdue.length ? <Section id="overdue" className="scroll-mt-20" title="Overdue" count={overdue.length}>
            <TaskRows open={open} rows={overdue} empty="" meta={(t) => <><span>{t.owner ?? 'No owner'}</span><span className="num font-semibold text-danger">Due {fmtDateTime(t.due_at)}</span></>} />
          </Section> : null}
          {blocked.length ? <Section id="blocked" className="scroll-mt-20" title="Blocked" count={blocked.length}>
            <TaskRows open={open} rows={blocked} empty="" meta={(t) => <><span>{t.impact ?? t.reason}</span><span>Next action: {t.next_action_holder ?? 'nobody named'}</span>{t.since ? <span className="num">since {fmtDateTime(t.since)}</span> : null}</>} />
          </Section> : null}
          </>}
          {c.work?.in_review.length ? (
            <Section id="review" className="scroll-mt-20" title="Waiting for review" count={c.work.in_review.length}>
              <TaskRows open={open} rows={c.work.in_review} empty="" meta={(t) => <><span>Reviewer: {t.reviewer ?? 'none'}</span>{t.submitted_at ? <span className="num">since {fmtDateTime(t.submitted_at)}</span> : null}</>} />
            </Section>
          ) : null}
          {c.decisions?.length ? (
            <Section id="decisions" className="scroll-mt-20" title="Decisions waiting" count={c.decisions.length}>
              {c.decisions.map((d) => (
                <RowLink key={d.request_id} href={decideAt(d.request_id)} refText={d.ref} title={d.title} meta={<><span>Waiting on {d.waiting_on ?? 'nobody'}</span><span className="num">since {fmtDateTime(d.waiting_since)}</span></>} />
              ))}
            </Section>
          ) : null}
          {c.purchases?.length ? <Section title="Purchase requests" count={c.purchases.length}>{c.purchases.map((x) => <ItemRow key={x.id} x={x} />)}</Section> : null}
          {lost(c.buying) ? <Section title="Purchases"><Missing x={c.buying} /></Section> : c.buying ? <BuyingSection b={c.buying} /> : null}
          {lost(c.contracts) ? <Section title="Contracts"><Missing x={c.contracts} /></Section> : c.contracts ? <ContractsSection r={c.contracts} /> : null}
          {lost(c.stock) ? <Section title="Stock"><Missing x={c.stock} /></Section> : c.stock ? <StockSection s={c.stock} /> : null}
          {c.tomorrow ? (
            <Section title="Due the next working day" count={c.tomorrow.length}>
              <TaskRows open={open} rows={c.tomorrow} empty="Nothing is due the next working day." meta={(t) => <><span>{t.owner ?? 'No owner'}</span><span className="num">Due {fmtDateTime(t.due_at)}</span></>} />
            </Section>
          ) : null}

          </Split>
        </>
      )}
    </>
  );
}
