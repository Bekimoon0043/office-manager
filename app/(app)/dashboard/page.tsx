import type { Control } from '@/lib/rollout';
import Link from 'next/link';
import type { Metadata } from 'next';
import { getMe, read, hasRole } from '@/lib/session';
import { fmtDateTime, fmtDay, fmtMoney, fmtRelative } from '@/lib/format';
import { compareDecisions, openRequestHrefs } from '@/lib/decisions';
import { BASIS_LABELS, stateLabel, subjectHref } from '@/lib/labels';
import type { NextStepInfo } from '@/lib/types';
import type { RenewalsOverview } from '@/lib/renewals';
import { ArrowRight } from 'lucide-react';
import { Changes, FocusCard, Folded, Hero, type Change, type Figure } from '@/components/home/parts';
import { Expandable } from '@/components/motion/expandable';
import { LinkPending } from '@/components/link-pending';
import { PlanBar } from '@/components/charts';
import { Donut } from '@/components/graphs/donut';
import { Bars, ChartCard, Columns } from '@/components/graphs/parts';
import { Skyline } from '@/components/graphs/skyline';
import { RenewalRow } from '@/components/renewal';
import { Badge, Empty, FilterChips, Notice, Row, RowLink, Section, Split, StateBadge } from '@/components/ui/display';
import { Table, Td, Th, Tr } from '@/components/ui/table';

export const metadata: Metadata = { title: 'Dashboard' };

type Progress = { status: string; accepted_pct?: number; reason?: string } | null;
type Project = {
  id: string; ref: string | null; name: string; stage: string; entry_route: string; paused: boolean; owner: string | null; mine: boolean;
  client: string | null; division: string | null; progress: Progress; planned_pct: number | null; next_step: NextStepInfo;
  open_tasks: number; overdue_tasks: number; blocked_tasks: number; pending_decisions: number; last_update: string | null; report_status: string | null;
};
type Dashboard = {
  scope: 'company' | 'division' | 'personal';
  projects: Project[];
  decisions: Array<{
    request_id: string; ref: string; title: string; action: string; requirement: string; label: string | null; state: string;
    opened_at: string | null; due_at: string | null; overdue: boolean | null; hold_reason: string | null; waiting_on: string | null; mine: boolean;
  }>;
  people: Array<{ person_id: string; name: string; division: string | null; open: number; overdue: number; blocked: number; to_acknowledge: number; in_review: number }> | null;
  intake_queue: Array<{ task_id: string; ref: string; title: string; since: string; requested_by: string | null; division: string | null }> | null;
  my_tasks: { open: number; overdue: number; due_today: number; in_review: number; blocked: number };
  scheduler: { last_success_at: string | null; stale: boolean; last_error: string | null } | null;
};
type Authority = { name: string | null; basis: string | null; status: string; original: string | null } | null;
type Attention = {
  kind: string; id: string; ref: string | null; title: string; reasons: string[]; holder: string | null; mine: boolean; action: string;
  since: string | null; late: boolean; project_ref: string | null; project_name: string | null; division: string | null;
};
type Brief = {
  as_of: string;
  authority: { tec: Authority; fin: Authority };
  attention: Attention[];
  coverage: Array<{ business_date: string; expected: number; produced: number; complete: number; missing: number; pending: number }>;
  changes: Change[];
  commercial: Array<{
    project_id: string; ref: string | null; name: string; stage: string; currency: string | null; contract_value: number | null; preliminary_value: number | null;
    pursuit_allowance: number | null; pursuit_spend: number | null; pursuit_spend_confirmed: boolean;
  }> | null;
  overdue_work: { overdue: number; dated: number; undated: number } | null;
  /** open work with every task in one group only */
  task_split: { late: number; blocked: number; to_accept: number; working: number; review: number };
  my_records: {
    to_acknowledge: Array<{ document_id: string; ref: string; title: string; issue_ref: string; since: string }>;
    held: Array<{ ref: string; title: string; due: string | null; overdue: boolean | null }>;
  };
  distribution: { unacknowledged: number; recalls_open: number } | null;
};

const ONGOING = ['mobilizing', 'executing', 'testing', 'aftercare'];
const POTENTIAL = ['intake', 'pursuit', 'submitted', 'awarded'];
/** Rows of a list before the rest folds away. */
const SHOWN = 5;

/** A headline figure. The warning colour is used only when there is something to act on. */
const figure = (label: string, value: number, href: string, o: { note?: string; tone?: 'danger' | 'warn' } = {}): Figure => ({ label, value, href, note: o.note, tone: value > 0 ? o.tone : undefined });

/** Who decides, in a few words. A vacancy is said out loud. */
const holderOf = (a: Authority) => (a?.status === 'ok' && a.name ? a.name : null);

function AuthorityFact({ label, a }: { label: string; a: Authority }) {
  return (
    <div>
      <dt className="text-muted">{label}</dt>
      {a && holderOf(a) ? <dd><span className="font-semibold">{a.name}</span> <span className="text-muted">({BASIS_LABELS[a.basis ?? ''] ?? a.basis}{a.original && a.original !== a.name ? `, acting for ${a.original}` : ''})</span></dd>
        : <dd className="font-semibold text-danger">No holder. Management must assign one.</dd>}
    </div>
  );
}

/** One line that answers its question. It opens to the figures behind the answer. */
function MoreRow({ title, answer, alert, startOpen, action, children }: { title: string; answer: React.ReactNode; alert?: boolean; startOpen?: boolean; action?: { href: string; label: string }; children: React.ReactNode }) {
  return (
    <Expandable
      startOpen={startOpen}
      summary={<span className="grid gap-x-6 sm:grid-cols-[14rem_minmax(0,1fr)]"><span className="font-semibold">{title}</span><span className={`${alert ? 'font-semibold text-danger' : 'text-muted'}`}>{answer}</span></span>}
    >
      {children}
      {action ? <Link href={action.href} className="tap mt-1 inline-flex min-h-11 items-center gap-1.5 text-sm font-semibold text-brand">{action.label}<ArrowRight className="size-4" aria-hidden="true" /></Link> : null}
    </Expandable>
  );
}

const lower = (t: string) => t.charAt(0).toLowerCase() + t.slice(1);
const count = (n: number, one: string, many: string) => `${n} ${n === 1 ? one : many}`;
/** The reasons that add something to the title. */
const why = (x: Attention) => x.reasons.filter((r) => r !== x.title).join('. ');

function AttentionRow({ x, href, now }: { x: Attention; href: string; now: Date }) {
  return (
    <RowLink
      href={href}
      emphasis={x.mine}
      refText={[x.ref, x.kind !== 'project' && x.project_name ? x.project_name : null].filter(Boolean).join(' · ')}
      title={x.title}
      meta={
        <>
          {why(x) ? <span className="w-full text-ink">{why(x)}</span> : null}
          <span><span className={x.holder ? 'font-semibold text-ink' : 'font-semibold text-danger'}>{x.mine ? 'You' : x.holder ?? 'Nobody holds this'}</span>: {lower(x.action)}</span>
        </>
      }
      right={x.since ? <span className={`num ${x.late ? 'font-semibold text-danger' : 'text-muted'}`} title={fmtDateTime(x.since)}>{fmtRelative(x.since, now)}</span> : null}
    />
  );
}

/** One project: how far it is against the plan. It opens to the next step, what is stuck and what waits for a decision. */
function ProjectLine({ p, now }: { p: Project; now: Date }) {
  const ok = p.progress?.status === 'ok';
  const accepted = Number(p.progress?.accepted_pct ?? 0);
  const gap = ok && p.planned_pct !== null ? p.planned_pct - accepted : null;
  const trouble = [p.report_status === 'update_missing' ? 'Site update missing' : null, p.overdue_tasks ? `${count(p.overdue_tasks, 'task', 'tasks')} late` : null].filter(Boolean);
  const counts: Array<[string, number, string]> = [
    ['Open work', p.open_tasks, ''], ['Late', p.overdue_tasks, 'text-danger'], ['On hold', p.blocked_tasks, 'text-warn'], ['Waiting for a decision', p.pending_decisions, 'text-warn'],
  ];
  return (
    <Expandable
      emphasis={p.mine}
      summary={
        <span className="grid gap-x-6 gap-y-2.5 md:grid-cols-[minmax(0,1fr)_minmax(0,1fr)]">
          <span className="block min-w-0">
            <span className="block text-base leading-snug font-semibold">{p.name}</span>
            <span className="block text-sm text-muted"><span className="num">{p.ref}</span> · {p.owner ?? <span className="font-semibold text-danger">No owner</span>}{p.division ? ` · ${p.division}` : ''}</span>
            {p.paused || trouble.length ? <span className="mt-1.5 flex flex-wrap gap-x-3 gap-y-1 text-sm">{p.paused ? <Badge tone="danger">Paused</Badge> : null}{trouble.length ? <span className="font-medium text-danger">{trouble.join(', ')}</span> : null}</span> : null}
          </span>
          <span className="block min-w-0 text-sm">
            {ok ? (
              <>
                <span className="mb-2 flex flex-wrap items-center justify-between gap-x-3 gap-y-1">
                  <span><span className="font-semibold">{pct(accepted)}</span> <span className="text-muted">done{p.planned_pct !== null ? `, plan ${pct(p.planned_pct)}` : ''}</span></span>
                  {gap === null ? <Badge>No plan dates</Badge> : gap > 0 ? <Badge tone="danger">Behind plan</Badge> : <Badge tone="ok">On plan</Badge>}
                </span>
                <PlanBar accepted={accepted} planned={p.planned_pct} />
              </>
            ) : p.progress ? <span className="font-semibold text-warn">Progress basis missing: {p.progress.reason}</span> : null}
          </span>
        </span>
      }
      aside={<OpenLink href={`/projects/${p.id}`} name={p.name} />}
    >
      <div className="space-y-3 text-sm">
        {p.next_step?.text ? <p><span className="font-semibold">Next: </span>{p.next_step.text}{p.next_step.holder_names ? <span className="text-muted"> With {p.next_step.holder_names}.</span> : null}</p> : null}
        <dl className="grid grid-cols-2 gap-2 sm:grid-cols-4">
          {counts.map(([label, value, tone]) => <div key={label} className="flex flex-col-reverse justify-end rounded-sm bg-paper px-3 py-2 ring-1 ring-rule"><dt className="text-xs text-muted">{label}</dt><dd className={`num text-lg leading-tight font-semibold ${value ? tone : 'text-muted'}`}>{value}</dd></div>)}
        </dl>
        <p className="text-muted">Stage: {stateLabel('project', p.stage).label} · {p.last_update ? <>Last update <span className="num" title={fmtDateTime(p.last_update)}>{fmtRelative(p.last_update, now)}</span></> : 'no update yet'}{p.client ? ` · Client: ${p.client}` : ''}</p>
      </div>
    </Expandable>
  );
}

function OpenLink({ href, name }: { href: string; name: string }) {
  return <Link href={href} aria-label={`Open ${name}`} className="tap relative my-3 inline-flex items-center gap-1.5 rounded-sm px-3 text-sm font-semibold text-brand transition-colors duration-100 hover:bg-brand-soft max-sm:min-w-11 max-sm:justify-center"><span className="max-sm:hidden">Open</span><ArrowRight className="size-4" aria-hidden="true" /><LinkPending /></Link>;
}

const pct = (v: number) => `${Math.round(v * 10) / 10}%`;

const KIND_BUTTON: Record<string, string> = { task: 'Open the task', project: 'Open the project', approval: 'Open the decision' };

export default async function DashboardPage({ searchParams }: { searchParams: Promise<{ division?: string }> }) {
  const sp = await searchParams;
  const me = await getMe();
  const [d, b, renewals, requestAt, controls] = await Promise.all([read<Dashboard>('dashboard'), read<Brief>('dashboard_brief'), read<RenewalsOverview>('renewals_overview'), openRequestHrefs(), read<Control[]>('record_controls')]);
  const stopped = controls.filter((c) => c.kind === 'continuity');
  // open cases, anything without a verified date, and what falls due in the next 90 days
  const dueRenewals = renewals.items.filter((x) => x.state !== 'ended' && (x.case || x.days_left === null || x.days_left <= 90));
  const now = new Date(b.as_of);

  const divisions = [...new Set(d.projects.map((p) => p.division).filter((x): x is string => Boolean(x)))].sort();
  const division = sp.division && divisions.includes(sp.division) ? sp.division : null;
  const projects = d.projects.filter((p) => !division || p.division === division);
  // what I hold comes first, then what is late, then the platform's own order
  const attention = b.attention.filter((x) => !division || x.division === division).sort((x, y) => Number(y.mine) - Number(x.mine) || Number(y.late) - Number(x.late));
  const ongoing = projects.filter((p) => ONGOING.includes(p.stage))
    .sort((x, y) => gapOf(y) - gapOf(x));
  const potential = projects.filter((p) => POTENTIAL.includes(p.stage));
  // what is late, by kind: the figure below counts tasks only
  const late = ([['task', 'task', 'tasks'], ['approval', 'decision', 'decisions'], ['project', 'project', 'projects']] as const)
    .map(([kind, one, many]) => { const n = attention.filter((x) => x.late && x.kind === kind).length; return n ? `${n} ${n === 1 ? one : many}` : null; }).filter(Boolean);
  const otherLate = attention.filter((x) => x.late && !['task', 'approval', 'project'].includes(x.kind)).length;
  if (otherLate) late.push(`${otherLate} other`);
  // counted per request, as on the Decisions page; the step that is mine speaks for its request
  const waiting = [...new Map([...d.decisions].sort((x, y) => Number(x.mine) - Number(y.mine)).map((x) => [x.request_id, x])).values()];
  const target = new Map<string, string>();
  for (const x of d.decisions) if (x.due_at && !(target.get(x.request_id)! <= x.due_at)) target.set(x.request_id, x.due_at);
  const place = (x: (typeof waiting)[number]) => ({ mine: x.mine && x.state === 'pending', due: target.get(x.request_id) ?? null, ref: x.ref });
  waiting.sort((x, y) => compareDecisions(place(x), place(y)));
  const mineDecisions = waiting.filter((x) => x.mine && x.state === 'pending');
  const company = d.scope === 'company';
  const latest = b.coverage[b.coverage.length - 1];
  const most = Math.max(1, ...(d.people ?? []).map((x) => x.open));
  const behind = d.projects.filter((p) => ONGOING.includes(p.stage) && gapOf(p) > 0).length;
  const allOngoing = d.projects.filter((p) => ONGOING.includes(p.stage)).length;
  const myNotes = [d.my_tasks.overdue ? `${d.my_tasks.overdue} late` : null, d.my_tasks.due_today ? `${d.my_tasks.due_today} due today` : null, d.my_tasks.blocked ? `${d.my_tasks.blocked} on hold` : null, d.my_tasks.in_review ? `${d.my_tasks.in_review} in review` : null].filter(Boolean).join(', ');
  const shownDecisions = mineDecisions.length ? mineDecisions : waiting;
  const mineRecords = b.my_records.to_acknowledge.length + b.my_records.held.length;
  const expired = dueRenewals.filter((x) => x.days_left !== null && x.days_left < 0).length;
  const lateReports = latest ? Math.max(latest.missing, latest.expected - latest.produced) : 0;
  const vacant = [holderOf(b.authority.tec) ? null : 'technical', holderOf(b.authority.fin) ? null : 'financial'].filter(Boolean);
  const busy = [...(d.people ?? [])].filter((p) => p.open).sort((x, y) => y.open - x.open || y.overdue - x.overdue).slice(0, 5);
  const towers = ongoing.filter((p) => p.progress?.status === 'ok').map((p) => ({ id: p.id, name: p.name, ref: p.ref, done: Number(p.progress!.accepted_pct ?? 0), plan: p.planned_pct, href: `/projects/${p.id}`, paused: p.paused }));
  const title = company ? 'Company dashboard' : d.scope === 'division' ? 'Division dashboard' : 'My dashboard';

  const commercial = b.commercial ? (
    <MoreRow title="Contract values" answer={b.commercial.length ? `${count(b.commercial.length, 'open project', 'open projects')} with figures` : 'No figures recorded for the open projects'} startOpen={me.is_fin && b.commercial.length > 0}>
      {b.commercial.length ? (
        <Table label="Contract values" minWidth="46rem" stickyFirst head={<><Th>Project</Th><Th num>Signed contract value</Th><Th num>Preliminary value</Th><Th num>Pursuit allowance</Th><Th num>Pursuit spend</Th></>}>
          {b.commercial.map((c) => (
            <Tr key={c.project_id}>
              <Td className="max-w-60"><Link href={`/projects/${c.project_id}`} className="font-semibold underline-offset-4 hover:underline">{c.name}</Link><span className="block text-muted"><span className="num">{c.ref}</span> · {stateLabel('project', c.stage).label}</span></Td>
              <Td num className="font-semibold">{c.contract_value !== null ? fmtMoney(c.contract_value, c.currency) : <span className="font-normal text-muted">Not signed</span>}</Td>
              <Td num>{c.preliminary_value !== null ? fmtMoney(c.preliminary_value, c.currency) : <span className="text-muted">Not recorded</span>}</Td>
              <Td num>{c.pursuit_allowance !== null ? fmtMoney(c.pursuit_allowance, c.currency) : <span className="text-muted">None approved</span>}</Td>
              <Td num>{c.pursuit_spend !== null ? <>{fmtMoney(c.pursuit_spend, c.currency)}{c.pursuit_spend_confirmed ? null : <span className="block text-warn">Not confirmed</span>}</> : <span className="text-muted">Unknown</span>}</Td>
            </Tr>
          ))}
        </Table>
      ) : null}
      <p className="pt-2 text-sm text-muted">A preliminary value is an estimate, not signed work. Certified, collected and outstanding amounts stay in the accounting system.</p>
    </MoreRow>
  ) : null;

  const at = (x: Attention) => (x.kind === 'approval' ? requestAt(x.id) : subjectHref(x.kind, x.id) ?? '/admin/exceptions');
  const focus = attention[0] ?? null;

  return (
    <div data-wide="">
        {d.scheduler?.stale ? (
          <Notice tone="danger" title="Reminders and daily reports are not running">
            {d.scheduler.last_success_at ? `The background worker last completed ${fmtRelative(d.scheduler.last_success_at, now)}.` : 'The background worker has not run yet.'}
            {d.scheduler.last_error ? ` Last error: ${d.scheduler.last_error}` : ''} Deadlines are still enforced when people act, but reminders, escalations and reports wait until the worker service is running.
          </Notice>
        ) : null}

        {stopped.length ? (
          <Notice tone="danger" title={`${stopped.map((c) => c.process).join(', ')}: do not use the platform for now`}>
            Write in: {[...new Set(stopped.map((c) => c.source))].join(', ')}. You are told when it opens again.
          </Notice>
        ) : null}

      <Hero
        title={title} kicker={<>As of {fmtDateTime(b.as_of)}</>} figuresLabel="Figures"
        lead={attention.length ? <><span className="font-semibold text-ink">{attention.length} {attention.length === 1 ? 'thing needs' : 'things need'} attention</span>{late.length ? <>. <span className="font-semibold text-danger">Late: {late.join(', ')}</span></> : null}{division ? ` in ${division}` : ''}</> : 'Nothing is overdue, on hold or without a decision maker.'}
        figures={[
          figure('Decisions for you', mineDecisions.length, '/approvals', { tone: 'warn', note: waiting.length > mineDecisions.length ? `${waiting.length} waiting in all` : undefined }),
          figure('Your tasks', d.my_tasks.open, '/tasks', { tone: d.my_tasks.overdue ? 'danger' : undefined, note: myNotes || undefined }),
          company && b.overdue_work
            ? figure('Late tasks, company', b.overdue_work.overdue, '/tasks?view=team&show=overdue', { tone: 'danger', note: b.overdue_work.dated ? `of ${b.overdue_work.dated} with a due time` : 'No task has a due time' })
            : figure('Receipts to confirm', b.my_records.to_acknowledge.length, '/documents?view=ack', { tone: 'warn' }),
          figure('Projects behind plan', behind, '#projects', { tone: 'danger', note: `of ${allOngoing} ongoing` }),
        ]}
      >
        {focus ? (
          <FocusCard
            label="Look here first" refText={[focus.ref, focus.kind !== 'project' ? focus.project_name : null].filter(Boolean).join(' · ')} title={focus.title}
            text={<>{why(focus) ? `${why(focus)}. ` : null}<span className="text-muted">{focus.mine ? 'You' : focus.holder ?? 'Nobody holds this'}: {lower(focus.action)}</span></>}
            href={at(focus)} ring={focus.late || (focus.mine && focus.kind === 'approval')} button={KIND_BUTTON[focus.kind] ?? 'Open the record'} late={focus.late}
            due={focus.since ? <span title={fmtDateTime(focus.since)}>{fmtRelative(focus.since, now)}</span> : null}
          />
        ) : null}
      </Hero>

      <div className="mb-5 grid gap-5 lg:grid-cols-2 xl:grid-cols-3">
        <ChartCard title={company ? 'Open tasks of the company' : 'Your open tasks'} note="Each task is counted once">
          <Donut
            unit={['task', 'tasks']} empty={company ? 'The company has no open task.' : 'You have no open task.'}
            parts={[
              { label: 'Late', value: b.task_split.late, ink: 'danger', href: `/tasks?${company ? 'view=team&' : ''}show=overdue` },
              { label: 'On hold', value: b.task_split.blocked, ink: 'warn', href: `/tasks?${company ? 'view=team&' : ''}show=blocked` },
              { label: 'Not accepted yet', value: b.task_split.to_accept, ink: 'chart-rest' },
              { label: 'In work', value: b.task_split.working, ink: 'ok' },
              { label: 'In review', value: b.task_split.review, ink: 'info', href: `/tasks?${company ? 'view=team&' : ''}show=review` },
            ]}
          />
        </ChartCard>
        {b.coverage.length ? (
          <ChartCard title="Daily reports" note="Complete reports. The frame is what was due.">
            <Columns unit={['report', 'reports']} few={7} height={190} items={b.coverage.map((r) => ({ key: r.business_date, label: String(Number(r.business_date.slice(8))), name: fmtDay(r.business_date), value: r.complete, of: r.expected, href: `/reports?date=${r.business_date}` }))} />
          </ChartCard>
        ) : null}
        {busy.length ? (
          <ChartCard title={company ? 'Who has the most work' : 'Work in my division'} note="Open tasks. Not a measure of performance." className="lg:max-xl:col-span-2">
            <Bars unit={['open task', 'open tasks']} items={busy.map((p) => ({ label: p.name, value: p.open, late: p.overdue, href: `/tasks?view=team&owner=${p.person_id}` }))} />
          </ChartCard>
        ) : null}
      </div>

      {divisions.length > 1 ? (
        <FilterChips
          label="Division" current={division}
          options={[{ key: null, label: 'All divisions', href: '/dashboard' }, ...divisions.map((x) => ({ key: x, label: x, href: `/dashboard?division=${x}` }))]}
        />
      ) : null}

      <Split className="xl:grid-cols-[minmax(0,5fr)_minmax(0,3fr)]" sideLabel="Decisions and records" side={
        <>
          <Section
            title={mineDecisions.length ? 'Decisions for you' : 'Waiting for others to decide'} count={shownDecisions.length}
            action={<Link href="/approvals" className="tap inline-flex items-center text-sm font-semibold text-brand">{waiting.length > mineDecisions.length && mineDecisions.length ? `All ${waiting.length} waiting` : 'All decisions'}</Link>}
          >
            {shownDecisions.length === 0 ? <Empty>No decision is waiting that you can see.</Empty> : (
              <Folded
                shown={SHOWN}
                rows={shownDecisions.map((x) => (
                  <RowLink
                    key={x.request_id} href={requestAt(x.request_id)} title={x.title}
                    meta={<><span className="num">{x.ref}</span>{mineDecisions.length ? null : <span>{x.waiting_on ? `With ${x.waiting_on}` : <span className="font-semibold text-danger">Nobody can decide this</span>}</span>}{x.opened_at ? <span className="num" title={fmtDateTime(x.opened_at)}>{fmtRelative(x.opened_at, now)}</span> : null}</>}
                    right={x.state === 'held' ? <Badge tone="danger">Held</Badge> : x.overdue ? <Badge tone="danger">Late</Badge> : null}
                  />
                ))}
              />
            )}
          </Section>

          {mineRecords ? (
            <Section title="Records in your hands" count={mineRecords}>
              {b.my_records.to_acknowledge.map((r) => <RowLink key={r.issue_ref} href={`/documents/${r.document_id}`} refText={`${r.issue_ref} · ${r.ref}`} title={r.title} emphasis meta={<span className="font-semibold text-ink">Confirm that you received it</span>} right={<span className="num text-muted">{fmtRelative(r.since, now)}</span>} />)}
              {b.my_records.held.map((r) => (
                <Row key={r.ref}>
                  <p className="num text-xs text-muted">{r.ref}</p><p className="font-semibold">{r.title}</p>
                  <p className={r.overdue ? 'font-semibold text-danger' : 'text-muted'}>{r.due ? `Return by ${fmtDateTime(r.due)}` : 'No return date'}</p>
                </Row>
              ))}
            </Section>
          ) : null}

          {d.intake_queue?.length ? (
            <Section title="Requests waiting for a lead" count={d.intake_queue.length}>
              <Folded
                shown={SHOWN}
                rows={d.intake_queue.map((t) => (
                  <RowLink key={t.task_id} href={`/tasks/${t.task_id}`} refText={t.ref} title={t.title} meta={<><span>From {t.requested_by ?? 'a colleague'}{t.division ? ` to ${t.division}` : ''}</span><span className="num">{fmtRelative(t.since, now)}</span></>} />
                ))}
              />
            </Section>
          ) : null}
        </>
      }>
          <Section title="Needs attention" count={attention.length}>
            {attention.length === 0 ? <Empty>Nothing is late, on hold, paused or without a decision maker{division ? ' in this division' : ''}.</Empty> : (
              <Folded shown={SHOWN} rows={attention.map((x) => <AttentionRow key={`${x.kind}-${x.id}`} x={x} href={at(x)} now={now} />)} />
            )}
          </Section>
      </Split>

      <Section
        id="projects" title="Projects" count={ongoing.length} className="mt-5"
      >
        {ongoing.length === 0 ? <Empty>No activated project{division ? ' in this division' : ''} is visible to you.</Empty> : <><div className="border-b border-rule"><Skyline towers={towers} /></div><Folded shown={SHOWN} rows={ongoing.map((p) => <ProjectLine key={p.id} p={p} now={now} />)} /></>}
      </Section>

      <Section title="More details" className="mt-5">
        {me.is_fin ? commercial : null}

        <MoreRow title="Potential projects" answer={potential.length ? `${count(potential.length, 'opportunity', 'opportunities')} open` : `No open opportunity${division ? ' in this division' : ''}`} action={{ href: '/projects?view=potential', label: 'All potential projects' }}>
          {potential.map((p) => (
            <RowLink
              key={p.id} href={`/projects/${p.id}`} refText={[p.ref, p.division].filter(Boolean).join(' · ')} title={p.name} emphasis={p.mine}
              meta={<><span className="w-full text-ink">{p.next_step?.text}</span>{p.next_step?.holder_names ? <span>With {p.next_step.holder_names}</span> : null}</>}
              right={<StateBadge kind="project" state={p.stage} />}
            />
          ))}
        </MoreRow>

        <MoreRow
          title="Daily reports" alert={lateReports > 0} action={{ href: latest ? `/reports?date=${latest.business_date}` : '/reports', label: 'Open the reports' }}
          answer={latest ? `${latest.complete} of ${latest.expected} complete for ${fmtDay(latest.business_date)}${latest.produced < latest.expected ? `, ${latest.expected - latest.produced} not produced` : latest.missing ? `, ${latest.missing} without a site update` : latest.pending ? `, ${latest.pending} awaiting review` : ''}` : 'No daily report has been due yet'}
        >
          {b.coverage.length ? (
            <Table label="Daily reports by day" head={<><Th>Day</Th><Th>Complete</Th><Th num>Produced</Th></>}>
              {[...b.coverage].reverse().slice(0, 7).map((r) => (
                <Tr key={r.business_date}>
                  <Td><Link href={`/reports?date=${r.business_date}`} className="underline-offset-4 hover:underline">{fmtDay(r.business_date)}</Link></Td>
                  <Td>
                    <span className="flex items-center gap-2">
                      <span aria-hidden="true" className="relative h-2 w-16 shrink-0 overflow-hidden rounded-r-[4px] bg-sunken"><span className="bar-in absolute inset-y-0 left-0 rounded-r-[4px] bg-brand" style={{ width: `${r.expected ? (r.complete / r.expected) * 100 : 0}%` }} /></span>
                      <span className="num whitespace-nowrap">{r.complete} of {r.expected}</span>
                    </span>
                  </Td>
                  <Td num className={r.produced < r.expected ? 'font-semibold text-danger' : 'text-muted'}>{r.produced} of {r.expected}</Td>
                </Tr>
              ))}
            </Table>
          ) : null}
          {d.scheduler && !d.scheduler.stale ? <p className="pt-2 text-sm text-muted">Reminders and reports last ran <span className="num">{fmtDateTime(d.scheduler.last_success_at)}</span>.</p> : null}
        </MoreRow>

        {d.people ? (
          <MoreRow
            title={company ? 'Who is busy' : 'Who is busy in my division'}
            answer={d.people.length ? `${count(d.people.filter((p) => p.open > 0).length, 'person has', 'people have')} open work${d.people.some((p) => p.overdue > 0) ? `, ${count(d.people.filter((p) => p.overdue > 0).length, 'has', 'have')} late tasks` : ''}` : 'No active employees'}
          >
            {d.people.length ? (
              <Table label="Work by person" minWidth="40rem" stickyFirst head={<><Th>Person</Th><Th className="w-1/4">Open work</Th><Th num>Late</Th><Th num>On hold</Th><Th num>Not accepted yet</Th><Th num>In review</Th></>}>
                {d.people.map((p) => (
                  <Tr key={p.person_id}>
                    <Td className="min-w-40"><Link className="font-semibold underline-offset-4 hover:underline" href={`/tasks?view=team&owner=${p.person_id}`}>{p.name}</Link>{p.person_id === me.person.id ? ' (you)' : ''}{p.division ? <span className="block text-muted">{p.division}</span> : null}</Td>
                    <Td><span className="flex items-center gap-2">{p.open ? <span aria-hidden="true" className="bar-in h-3 rounded-r-[4px] bg-brand" style={{ width: `${(p.open / most) * 80}%` }} /> : null}<span className="num">{p.open}</span></span></Td>
                    <Td num className={p.overdue ? 'font-semibold text-danger' : 'text-muted'}>{p.overdue}</Td>
                    <Td num className={p.blocked ? 'font-semibold text-warn' : 'text-muted'}>{p.blocked}</Td>
                    <Td num className={p.to_acknowledge ? 'font-semibold text-warn' : 'text-muted'}>{p.to_acknowledge}</Td>
                    <Td num className="text-muted">{p.in_review}</Td>
                  </Tr>
                ))}
              </Table>
            ) : null}
            <p className="pt-2 text-sm text-muted">Counts show current load only. They do not measure performance.{b.overdue_work?.undated ? ` ${count(b.overdue_work.undated, 'open task has', 'open tasks have')} no due time.` : ''}</p>
          </MoreRow>
        ) : null}

        {dueRenewals.length ? (
          <MoreRow title="Licenses and renewals" alert={expired > 0} answer={`${dueRenewals.length} to follow up${expired ? `, ${expired} past the date` : ''}`} action={{ href: '/renewals', label: 'All renewals' }}>
            {dueRenewals.slice(0, 6).map((x) => <RenewalRow key={x.id} x={x} />)}
          </MoreRow>
        ) : null}

        <MoreRow title="Who decides" alert={vacant.length > 0} answer={vacant.length ? `Nobody holds ${vacant.join(' and ')} decisions` : `Technical: ${holderOf(b.authority.tec)}. Financial: ${holderOf(b.authority.fin)}`} action={{ href: '/routing', label: 'See who decides what' }}>
          <dl className="grid gap-3 text-sm sm:grid-cols-2"><AuthorityFact label="Technical decisions" a={b.authority.tec} /><AuthorityFact label="Financial decisions" a={b.authority.fin} /></dl>
        </MoreRow>

        {me.is_fin ? null : commercial}

        {b.distribution && (company || hasRole(me, 'DOC')) && (b.distribution.unacknowledged || b.distribution.recalls_open) ? (
          <MoreRow title="Documents sent out" answer={`${count(b.distribution.unacknowledged, 'receipt', 'receipts')} not confirmed`}>
            <p className="text-sm"><span className="font-semibold">{b.distribution.unacknowledged}</span> receipts not confirmed. <span className="font-semibold">{b.distribution.recalls_open}</span> recalls not confirmed.</p>
          </MoreRow>
        ) : null}

        {controls.length ? (
          <MoreRow title="Where the official record is" alert={stopped.length > 0} answer={stopped.length ? `${count(stopped.length, 'process', 'processes')} outside the platform for now` : count(controls.length, 'process', 'processes')}>
            {controls.map((c) => <Row key={c.process}><p className="font-semibold">{c.process}</p><p className={c.kind === 'continuity' ? 'font-semibold text-danger' : ''}>{c.source}</p><p className="num text-muted">Since {fmtDateTime(c.from_at)}</p></Row>)}
          </MoreRow>
        ) : null}

        <MoreRow title="Recent changes" answer={b.changes.length ? <>Last change {fmtRelative(b.changes[0].at, now)}</> : 'No change in your projects in the last 7 days'}>
          {b.changes.length ? <Changes items={b.changes.slice(0, 12)} now={now} /> : null}
        </MoreRow>
      </Section>
    </div>
  );
}

/** Points behind plan. Projects without a plan sort after those with one. */
function gapOf(p: Project): number {
  return p.progress?.status === 'ok' && p.planned_pct !== null ? p.planned_pct - Number(p.progress.accepted_pct) : -1000;
}
