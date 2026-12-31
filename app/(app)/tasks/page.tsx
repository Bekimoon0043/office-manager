import Link from 'next/link';
import type { Metadata } from 'next';
import { loadTaskList } from '@/lib/core/queries';
import { TASK_FILTERS as SHOW, TASK_VIEWS as VIEWS, type TaskFilter as Show, type TaskView as View } from '@/lib/core/types';
import { fmtDateTime, fmtRelative } from '@/lib/format';
import { TaskRow } from '@/components/decisions/task-row';
import { LinkPending } from '@/components/link-pending';
import { AttentionRing } from '@/components/motion/attention-ring';
import { Donut } from '@/components/graphs/donut';
import { ChartCard } from '@/components/graphs/parts';
import { SettledList } from '@/components/motion/settled-list';
import { Empty, FilterChips, NextStep, PageHeader, Section, Tabs } from '@/components/ui/display';
import { Button } from '@/components/ui/button';

export const metadata: Metadata = { title: 'Tasks' };

// what the owner does next in each state, in the words of Home
const MOVE: Record<string, string> = { assigned: 'Acknowledge', ready: 'Start', active: 'Complete and submit', correction: 'Correct and resubmit' };

export default async function TasksPage({ searchParams }: { searchParams: Promise<{ view?: string; show?: string; owner?: string }> }) {
  const sp = await searchParams;
  const { view, names, filter: show, owner, rows, groups, first, firstIsLate } = await loadTaskList(sp);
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
        <AttentionRing on={firstIsLate}>
          <NextStep mine label="Look here first" text={<>{first.kind === 'personal' ? 'Finish' : MOVE[first.state]}: {first.title}</>}>
            <Button asChild variant="primary"><Link href={`/tasks/${first.id}`} className="relative">Open the task<LinkPending /></Link></Button>
            {first.due_at ? <span className={`num self-center px-2 text-sm ${firstIsLate ? 'font-semibold text-danger' : 'text-muted'}`} title={fmtDateTime(first.due_at)}>{firstIsLate ? 'Was due' : 'Due'} {fmtRelative(first.due_at)}</span> : null}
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
                owner: view === 'mine' ? null : t.owner_id ? names.get(t.owner_id) ?? 'Owner' : 'No owner yet', late: g.key === 'late' && t.due_at ? fmtRelative(t.due_at) : null,
              }} />
            ))}
          </SettledList>
        </Section>
      ))}
    </>
  );
}
