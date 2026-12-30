import Link from 'next/link';
import type { Metadata } from 'next';
import { getMe } from '@/lib/session';
import { peopleNames } from '@/lib/data';
import { createClient } from '@/lib/supabase/server';
import { dayInCompanyTz, fmtDateTime, fmtRelative, todayInCompanyTz } from '@/lib/format';
import { TaskRow } from '@/components/decisions/task-row';
import { LinkPending } from '@/components/link-pending';
import { AttentionRing } from '@/components/motion/attention-ring';
import { Donut } from '@/components/graphs/donut';
import { ChartCard } from '@/components/graphs/parts';
import { SettledList } from '@/components/motion/settled-list';
import { Empty, FilterChips, NextStep, PageHeader, Section, Tabs } from '@/components/ui/display';
import { Button } from '@/components/ui/button';

export const metadata: Metadata = { title: 'Tasks' };

const OPEN = ['assigned', 'ready', 'active', 'blocked', 'correction', 'review', 'approved'];
const VIEWS = {
  mine: 'Mine',
  sent: 'Sent by me',
  team: 'Team',
  done: 'Finished',
} as const;
type View = keyof typeof VIEWS;
const WORKING = ['assigned', 'ready', 'active', 'blocked', 'correction'];
const SHOW = { overdue: 'Overdue', today: 'Due today', blocked: 'On hold', review: 'In review' } as const;
type Show = keyof typeof SHOW;
// what the owner does next in each state, in the words of Home
const MOVE: Record<string, string> = { assigned: 'Acknowledge', ready: 'Start', active: 'Complete and submit', correction: 'Correct and resubmit' };

type Row = {
  id: string; ref: string; title: string; state: string; kind: string; due_at: string | null; owner_id: string | null;
  creator_id: string; project_id: string | null; priority: string | null; updated_at: string;
};

export default async function TasksPage({ searchParams }: { searchParams: Promise<{ view?: string; show?: string; owner?: string }> }) {
  const sp = await searchParams;
  const view: View = sp.view && sp.view in VIEWS ? (sp.view as View) : 'mine';
  const me = await getMe();
  const supabase = await createClient();
  const names = await peopleNames();

  let q = supabase.from('tasks').select('id, ref, title, state, kind, due_at, owner_id, creator_id, project_id, priority, updated_at').limit(200);
  if (view === 'mine') q = q.eq('owner_id', me.person.id).in('state', OPEN).order('due_at', { ascending: true, nullsFirst: false });
  else if (view === 'sent') q = q.eq('creator_id', me.person.id).neq('kind', 'personal').in('state', ['draft', 'requested', ...OPEN]).order('updated_at', { ascending: false });
  // Team: every open controlled task the access rules let this person see (their projects, division or the company for management)
  else if (view === 'team') q = q.eq('kind', 'controlled').in('state', ['requested', ...OPEN]).order('due_at', { ascending: true, nullsFirst: false });
  else q = q.in('state', ['closed', 'declined', 'cancelled']).order('updated_at', { ascending: false });
  const { data, error } = await q;
  if (error) throw new Error(error.message);
  const now = Date.now();
  const today = todayInCompanyTz();
  const show = view !== 'done' && sp.show && sp.show in SHOW ? (sp.show as Show) : null;
  const owner = view === 'team' && sp.owner && names.has(sp.owner) ? sp.owner : null;
  const matches = (t: Row, s: Show | null) => {
    if (s === null) return true;
    if (s === 'review') return t.state === 'review';
    if (s === 'blocked') return t.state === 'blocked';
    if (!t.due_at || !WORKING.includes(t.state)) return false;
    return s === 'overdue' ? new Date(t.due_at).getTime() < now : dayInCompanyTz(t.due_at) === today;
  };
  const rows = ((data ?? []) as Row[]).filter((t) => (!owner || t.owner_id === owner) && matches(t, show));
  // by what has to happen first; finished work stays in one list, the last change on top
  const groupOf = (t: Row) => {
    if (view === 'done') return 'done';
    if (['draft', 'requested'].includes(t.state)) return 'before';
    if (!WORKING.includes(t.state)) return 'review';
    if (!t.due_at) return 'open';
    return new Date(t.due_at).getTime() < now ? 'late' : dayInCompanyTz(t.due_at) === today ? 'today' : 'later';
  };
  const groups = [['late', 'Overdue'], ['today', 'Due today'], ['later', 'Coming up'], ['open', 'No due time'], ['review', 'In review or approved'], ['before', 'Not assigned yet'], ['done', 'Finished']]
    .map(([key, title]) => ({ key, title, rows: rows.filter((t) => groupOf(t) === key) })).filter((g) => g.rows.length);
  // look here first: what is late, then what came back, then what is due next. Work on hold waits for others.
  const able = view === 'mine' && !show ? rows.filter((t) => t.state in MOVE) : [];
  const first = able.find((t) => groupOf(t) === 'late') ?? able.find((t) => t.state === 'correction') ?? able[0];
  const firstLate = first ? groupOf(first) === 'late' : false;
  const link = (o: { show?: string | null; owner?: string | null }) => {
    const q = new URLSearchParams();
    if (view !== 'mine') q.set('view', view);
    const s = o.show === undefined ? show : o.show, w = o.owner === undefined ? owner : o.owner;
    if (s) q.set('show', s);
    if (w) q.set('owner', w);
    return q.size ? `/tasks?${q}` : '/tasks';
  };

  return (
    <>
      <PageHeader title="Tasks" actions={<Button asChild variant="primary"><Link href="/tasks/new">New task</Link></Button>} />
      <Tabs current={view} tabs={(Object.keys(VIEWS) as View[]).map((k) => ({ key: k, label: VIEWS[k], href: k === 'mine' ? '/tasks' : `/tasks?view=${k}` }))} />
      {view !== 'done' ? (
        <FilterChips label="Show" current={show} options={[{ key: null, label: 'All open', href: link({ show: null }) }, ...(Object.keys(SHOW) as Show[]).map((k) => ({ key: k, label: SHOW[k], href: link({ show: k }) }))]} />
      ) : null}
      {owner ? (
        <p className="mb-4 flex flex-wrap items-center gap-3 text-sm">
          <span>Owner: <span className="font-semibold">{names.get(owner)}</span></span>
          <Link href={link({ owner: null })} className="tap inline-flex min-h-11 items-center font-semibold text-brand underline-offset-4 hover:underline">Clear</Link>
        </p>
      ) : null}
      {first ? (
        <AttentionRing on={firstLate}>
          <NextStep mine label="Look here first" text={<>{first.kind === 'personal' ? 'Finish' : MOVE[first.state]}: {first.title}</>}>
            <Button asChild variant="primary"><Link href={`/tasks/${first.id}`} className="relative">Open the task<LinkPending /></Link></Button>
            {first.due_at ? <span className={`num self-center px-2 text-sm ${firstLate ? 'font-semibold text-danger' : 'text-muted'}`} title={fmtDateTime(first.due_at)}>{firstLate ? 'Was due' : 'Due'} {fmtRelative(first.due_at)}</span> : null}
          </NextStep>
        </AttentionRing>
      ) : null}
      {view !== 'done' && !show && groups.length > 1 ? (
        <ChartCard title="When this work is due" className="mb-5 max-w-xl">
          <Donut unit={['task', 'tasks']} parts={([['late', 'Overdue', 'danger'], ['today', 'Due today', 'chart-3'], ['later', 'Coming up', 'chart-1'], ['open', 'No due time', 'chart-rest'], ['review', 'In review or approved', 'chart-2'], ['before', 'Not assigned yet', 'chart-4']] as const).map(([k, label, ink]) => ({ label, ink, value: groups.find((g) => g.key === k)?.rows.length ?? 0 })).filter((x) => x.value)} />
        </ChartCard>
      ) : null}
      {rows.length === 0 ? (
        <Section title={show ? `${VIEWS[view]}: ${SHOW[show].toLowerCase()}` : VIEWS[view]} count={0}>
          <Empty>
            {show || owner ? <>No work matches this view. <Link href={link({ show: null, owner: null })} className="font-semibold text-brand underline">Clear filters</Link></>
              : view === 'mine' ? 'You have no open tasks.' : view === 'sent' ? 'You have not sent any open requests or assignments.'
              : view === 'team' ? 'No open team work is visible to you.' : 'No finished work yet.'}
          </Empty>
        </Section>
      ) : groups.map((g) => (
        <Section key={g.key} title={g.title} count={g.rows.length} className="mb-5">
          <SettledList>
            {g.rows.map((t) => (
              <TaskRow key={t.id} t={{
                id: t.id, ref: t.ref, title: t.title, state: t.state, personal: t.kind === 'personal', due: t.due_at ? fmtDateTime(t.due_at) : null,
                owner: view === 'mine' ? null : t.owner_id ? names.get(t.owner_id) ?? 'Owner' : 'No owner yet', late: groupOf(t) === 'late' ? fmtRelative(t.due_at) : null,
              }} />
            ))}
          </SettledList>
        </Section>
      ))}
    </>
  );
}
