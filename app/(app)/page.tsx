import Link from 'next/link';
import { getMe, read } from '@/lib/session';
import { CircleCheck } from 'lucide-react';
import { fmtDateTime, fmtDay, fmtRelative } from '@/lib/format';
import { compareDecisions, openRequestHrefs } from '@/lib/decisions';
import { subjectHref } from '@/lib/labels';
import { lacksTwoStep, TwoStepNotice } from '@/components/two-step-notice';
import { Badge, Empty, RowLink, Section, Split, StateBadge } from '@/components/ui/display';
import { DecisionRow } from '@/components/home/decision-row';
import { Changes, FocusCard, Folded, greeting, Hero, QuickActions, type Change } from '@/components/home/parts';

export const metadata = { title: 'Home' };

type NextItem = {
  kind: string; rank: number; type: string; id: string; ref: string | null; title: string; action: string;
  detail?: string | null; due_at?: string | null; since?: string | null; state?: string | null; overdue?: boolean;
};
type WaitingItem = { type: string; id: string; ref: string | null; title: string; state: string; since: string | null; waiting_on: string | null };
type ExceptionItem = {
  id: string; kind: string; summary: string; action_needed: string | null; subject_type: string | null; subject_id: string | null;
  subject_ref: string | null; opened_at: string; owner: string | null;
};
type MyWork = {
  next: NextItem[]; waiting: WaitingItem[]; unread: number;
  management: { exceptions: ExceptionItem[]; unowned_processes: Array<{ id: string; name: string }> } | null;
};

const KIND_LABEL: Record<string, string> = {
  growth: 'Growth', rollout: 'Rollout', assist: 'Assistance', decision: 'Decision', task: 'Task', reminder: 'Reminder', intake: 'Work request', follow_up: 'Hold to clear', deadline: 'Due time request',
  dispute: 'Disputed assignment', verify: 'Agreement check', log: 'Daily log', report: 'Daily report', project: 'Project', record: 'Record', draft: 'Draft', renewal: 'Renewal', quality: 'Quality', engineering: 'Technical', stock: 'Stock', buying: 'Purchasing', contracts: 'Contracts', office: 'Office', reporting: 'Reports and reviews',
};

const hrefOf = (n: NextItem) => (n.type === 'log' ? `/reports/logs/${n.id}` : (subjectHref(n.type, n.id) ?? '/'));
const TYPE_BUTTON: Record<string, string> = { task: 'Open the task', log: 'Open the daily log', report: 'Open the report', project: 'Open the project', approval: 'Open to decide' };

const HOUR = 3_600_000;

const byDue = (items: NextItem[]) => [...items].sort((a, b) => (a.due_at ? Date.parse(a.due_at) : Infinity) - (b.due_at ? Date.parse(b.due_at) : Infinity) || 0);

/** By due date, the nearest first. Work without a date keeps the order the platform ranked. */
function byTime(items: NextItem[], now: number): Array<{ title: string; items: NextItem[] }> {
  const groups = { day: [] as NextItem[], week: [] as NextItem[], later: [] as NextItem[], undated: [] as NextItem[] };
  for (const n of byDue(items)) {
    const left = n.due_at ? Date.parse(n.due_at) - now : null;
    groups[left === null ? 'undated' : left <= 24 * HOUR ? 'day' : left <= 7 * 24 * HOUR ? 'week' : 'later'].push(n);
  }
  return [
    { title: 'Due within 24 hours', items: groups.day }, { title: 'Due within 7 days', items: groups.week },
    { title: 'Due later', items: groups.later }, { title: 'No due date', items: groups.undated },
  ].filter((g) => g.items.length);
}

function TodoRow({ n }: { n: NextItem }) {
  return (
    <RowLink
      href={hrefOf(n)}
      refText={[KIND_LABEL[n.kind] ?? n.kind, n.ref].filter(Boolean).join(' · ')}
      title={n.title}
      meta={
        <>
          <span className="font-medium text-ink">{n.action}</span>
          {n.detail ? <span>{n.detail}</span> : null}
        </>
      }
      right={
        <>
          {n.overdue ? <Badge tone="danger">Overdue</Badge> : null}
          {n.state && (n.type === 'task' || n.type === 'renewal_case') ? <StateBadge kind="task" state={n.state} /> : null}
          {n.due_at ? <span className="num text-muted" title={fmtDateTime(n.due_at)}>Due {fmtRelative(n.due_at)}</span> : null}
        </>
      }
    />
  );
}

export default async function HomePage() {
  const me = await getMe();
  const [work, brief, requestAt] = await Promise.all([read<MyWork>('my_work'), read<{ changes: Change[] }>('dashboard_brief'), openRequestHrefs()]);
  const now = new Date();
  const first = me.person.name.split(' ')[0];
  // held work belongs to whoever can remove the hold; it is followed here, not counted as mine to do (Vol 12 p.1)
  const onHold = (n: NextItem) => (n.type === 'task' || n.type === 'renewal_case') && n.kind !== 'follow_up' && n.state === 'blocked';
  const past = (n: NextItem) => n.overdue === true || (n.kind === 'decision' && Boolean(n.due_at) && Date.parse(n.due_at!) < now.getTime());
  // one request can wait for me at two steps; it is one decision, as on the Decisions page
  const steps = new Map<string, NextItem>();
  const todo = work.next.filter((n) => !onHold(n)).flatMap((n) => {
    if (n.kind !== 'decision') return [n];
    const seen = steps.get(n.id);
    if (seen) { seen.detail = [...new Set([seen.detail, n.detail].filter(Boolean))].join(', ') || null; return []; }
    const one = { ...n };
    steps.set(n.id, one);
    return [one];
  });
  const held = work.next.filter(onHold);
  // decisions stand in the order of the desk, the rest as the platform ranked it
  const decisions = todo.filter((n) => n.kind === 'decision').sort((a, b) => compareDecisions({ due: a.due_at ?? null, ref: a.ref }, { due: b.due_at ?? null, ref: b.ref }));
  const doing = todo.filter((n) => n.kind !== 'decision');
  const late = doing.filter(past);
  const groups = byTime(doing.filter((n) => !past(n)), now.getTime());
  const ordered = [...decisions, ...doing], focus = ordered.find(past) ?? byDue(ordered)[0] ?? null;
  const mgt = work.management;
  const blocked = held.length + (mgt ? mgt.exceptions.length + mgt.unowned_processes.length : 0);
  const pastCount = todo.filter(past).length;
  // the place in the list is part of a key only where one record appears twice
  const keys = new Map<string, number>();
  const unique = (n: NextItem) => { const k = `${n.kind}-${n.id}-${n.action}-${n.detail ?? ''}`; const c = keys.get(k) ?? 0; keys.set(k, c + 1); return `${k}-${c}`; };
  const rows = (items: NextItem[]) => items.map((n) => <TodoRow key={unique(n)} n={n} />);

  // what there is to do comes first; an empty list never pushes it down
  const decide = (
    <Section
      id="decide" title="Needs your decision" count={decisions.length}
      action={<Link href="/approvals" className="tap inline-flex min-h-11 items-center text-sm font-semibold text-brand">All decisions</Link>}
    >
      {decisions.length === 0 ? <Empty>No request is waiting for your decision.</Empty> : (
        <Folded
          shown={5}
          rows={decisions.map((n) => (
            <DecisionRow
              key={unique(n)}
              d={{ id: n.id, href: requestAt(n.id), ref: n.ref, title: n.title, step: n.detail ?? null, late: past(n), due: n.due_at ? `${past(n) ? 'Review target was' : 'Decide'} ${fmtRelative(n.due_at, now)}` : null, dueTitle: fmtDateTime(n.due_at) }}
            />
          ))}
        />
      )}
    </Section>
  );
  const actions = (
    <Section id="actions" title="Available actions" count={doing.length}>
      {doing.length === 0 ? <Empty>No tasks or reviews are assigned to you. New work appears here as soon as it is routed to you.</Empty> : (
        <>
          {late.length ? <Group id="overdue" title="Overdue" n={late.length} late><Folded rows={rows(late)} /></Group> : null}
          {groups.map((g) => <Group key={g.title} title={g.title} n={g.items.length}><Folded shown={5} rows={rows(g.items)} /></Group>)}
        </>
      )}
    </Section>
  );

  return (
    <>
      <Hero
        kicker={fmtDay(now)} title={`${greeting(now)}, ${first}`} figuresLabel="My work"
        lead={todo.length ? <><span className="font-semibold text-ink">{todo.length} {todo.length === 1 ? 'item needs' : 'items need'} you</span>{pastCount ? <>, <span className="font-semibold text-danger">{pastCount} overdue</span></> : null}</> : 'Nothing is waiting on you.'}
        figures={[
          { label: 'Decide', value: decisions.length, href: '#decide' },
          { label: 'Overdue', value: pastCount, tone: 'danger', href: pastCount ? (late.length ? '#overdue' : '#decide') : undefined },
          { label: 'To do', value: doing.length, href: '#actions' },
          { label: 'Blocked', value: blocked, tone: 'warn', href: '#blocked' },
          { label: 'Waiting', value: work.waiting.length, href: '#waiting' },
        ]}
      >
        {focus ? <Focus n={focus} href={focus.type === 'approval' ? requestAt(focus.id) : hrefOf(focus)} late={past(focus)} now={now} /> : (
          <p className="flex items-center gap-3 rounded-lg bg-paper/60 px-5 py-5 ring-1 ring-rule"><CircleCheck className="size-6 shrink-0 text-ok" aria-hidden="true" />New work appears here as soon as it is routed to you.</p>
        )}
      </Hero>
      {lacksTwoStep(me) ? <TwoStepNotice /> : null}

      <Split
        className="xl:grid-cols-[minmax(0,5fr)_minmax(0,3fr)]" sideLabel="Blocked work and changes"
        side={
          <>
            <Section
              id="blocked" title="Blocked" count={blocked}
              action={mgt ? <Link href="/admin/exceptions" className="tap inline-flex min-h-11 items-center text-sm font-semibold text-brand">Open the exception queue</Link> : null}
            >
              {blocked === 0 ? <Empty>{mgt ? 'Nothing is on hold and there are no open exceptions. Vacant authorities, conflicts and failed automation are listed here.' : 'None of your work is on hold.'}</Empty> : (
                <Folded
                  shown={5}
                  rows={[
                    ...held.map((n, i) => (
                      <RowLink
                        key={`hold-${n.id}-${i}`} href={subjectHref(n.type, n.id) ?? '/tasks'} refText={['On hold', n.ref].filter(Boolean).join(' · ')} title={n.title}
                        meta={<><span className="w-full text-ink">{n.detail ?? 'Waiting for the hold to be removed'}</span>{n.overdue ? <Badge tone="danger">Overdue</Badge> : null}{n.due_at ? <span className="num" title={fmtDateTime(n.due_at)}>Due {fmtRelative(n.due_at, now)}</span> : null}</>}
                      />
                    )),
                    ...(mgt?.exceptions ?? []).map((e) => (
                      <RowLink
                        key={e.id} emphasis={e.owner === me.person.name}
                        href={subjectHref(e.subject_type, e.subject_id) ?? '/admin/exceptions'}
                        refText={[sentence(e.kind.replace(/_/g, ' ')), e.subject_ref].filter(Boolean).join(' · ')}
                        title={e.summary}
                        meta={<>{e.action_needed ? <span className="w-full">{e.action_needed}</span> : null}<span>{e.owner ? <>With <span className="font-medium text-ink">{e.owner === me.person.name ? 'you' : e.owner}</span></> : 'With management'}</span><span className="num" title={fmtDateTime(e.opened_at)}>{fmtRelative(e.opened_at, now)}</span></>}
                      />
                    )),
                    ...(mgt?.unowned_processes ?? []).map((p) => (
                      <RowLink key={p.id} href="/admin/processes" title={`${p.name} has no owner`} meta={<span>Name an owner and a backup</span>} />
                    )),
                  ]}
                />
              )}
            </Section>

            <Section title="Recent changes" action={<Link href="/dashboard" className="tap inline-flex min-h-11 items-center text-sm font-semibold text-brand">Dashboard</Link>}>
              {brief.changes.length === 0 ? <Empty>No recorded change in your projects in the last 7 days.</Empty> : <Changes items={brief.changes.slice(0, 7)} now={now} />}
            </Section>

            <Section id="waiting" title="Waiting on others" count={work.waiting.length}>
              {work.waiting.length === 0 ? <Empty>Nothing you sent is waiting on someone else.</Empty> : (
                <Folded
                  shown={5}
                  rows={work.waiting.map((w) => (
                    <RowLink
                      key={`${w.type}-${w.id}`}
                      href={w.type === 'approval' ? requestAt(w.id) : subjectHref(w.type, w.id) ?? '/'}
                      refText={w.ref}
                      title={w.title}
                      meta={<><span>{!w.waiting_on ? 'With no eligible person. Management has been alerted' : w.type === 'approval' ? `Step: ${w.waiting_on}` : `With ${w.waiting_on}`}</span>{w.since ? <span className="num" title={fmtDateTime(w.since)}>{fmtRelative(w.since, now)}</span> : null}</>}
                    />
                  ))}
                />
              )}
            </Section>
          </>
        }
      >
        {decisions.length ? decide : actions}
        <QuickActions />
        {decisions.length ? actions : decide}
      </Split>
    </>
  );
}

const sentence = (s: string) => s.charAt(0).toUpperCase() + s.slice(1);

function Group({ id, title, n, late, children }: { id?: string; title: string; n: number; late?: boolean; children: React.ReactNode }) {
  return (
    <div id={id}>
      <h3 className={`flex items-center gap-2 border-b border-rule bg-ground px-4 py-2 text-sm sm:px-5 ${late ? 'text-danger' : ''}`}>{title}<span className="num font-normal text-muted">{n}</span></h3>
      {children}
    </div>
  );
}

/** The one thing to do first. */
function Focus({ n, href, late, now }: { n: NextItem; href: string; late: boolean; now: Date }) {
  return (
    <FocusCard
      ring label="Start here" refText={[KIND_LABEL[n.kind] ?? n.kind, n.ref].filter(Boolean).join(' · ')} title={n.title}
      text={n.kind === 'decision' ? <>Your decision is needed{n.detail ? <span className="text-muted">: {n.detail}</span> : null}</> : <>{n.action}{n.detail ? <span className="text-muted"> · {n.detail}</span> : null}</>}
      href={href} button={TYPE_BUTTON[n.type] ?? 'Open the record'} late={late}
      due={n.due_at ? <>{late ? 'Was due' : 'Due'} {fmtRelative(n.due_at, now)}<span className="max-sm:hidden">, {fmtDateTime(n.due_at)}</span></> : null}
    />
  );
}
