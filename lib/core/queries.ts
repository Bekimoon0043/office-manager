import 'server-only';

import { getMe, read } from '@/lib/session';
import { createClient } from '@/lib/supabase/server';
import { peopleNames } from '@/lib/data';
import { openRequestHrefs, requestHref } from '@/lib/decisions';
import { dayInCompanyTz, todayInCompanyTz } from '@/lib/format';
import type { Approval } from '@/lib/types';
import { decisionRequestMap, groupDecisionGates } from './decision-desk';
import {
  TASK_FILTERS, TASK_VIEWS, type ClosedDecision, type DecisionDeskModel, type DecisionGate,
  type DashboardBriefReadModel, type DashboardModel, type DashboardReadModel, type HomeModel, type HomeWork,
  type TaskFilter, type TaskListModel, type TaskRow, type TaskView,
} from './types';

// Compatibility transport for specialist routes while their typed read models
// are extracted. New core screens should use a named loader below instead.
export { read } from '@/lib/session';

const OPEN_TASK_STATES = ['assigned', 'ready', 'active', 'blocked', 'correction', 'review', 'approved'];
const WORKING_TASK_STATES = ['assigned', 'ready', 'active', 'blocked', 'correction'];
type SearchParams = Record<string, string | undefined>;

export async function loadHomeModel(): Promise<HomeModel> {
  const [me, work, brief, requestAt] = await Promise.all([
    getMe(), read<HomeWork>('my_work'),
    read<{ changes: HomeModel['brief']['changes'] }>('dashboard_brief'),
    openRequestHrefs(),
  ]);
  return { me, work, brief, requestAt };
}

export async function loadDashboardModel(): Promise<DashboardModel> {
  const [me, dashboard, brief, renewals, requestAt, controls] = await Promise.all([
    getMe(),
    read<DashboardReadModel>('dashboard'),
    read<DashboardBriefReadModel>('dashboard_brief'),
    read<DashboardModel['renewals']>('renewals_overview'),
    openRequestHrefs(),
    read<DashboardModel['controls']>('record_controls'),
  ]);
  return { me, dashboard, brief, renewals, controls, requestAt };
}

export async function loadTaskList(params: SearchParams): Promise<TaskListModel> {
  const requestedView = params.view;
  const view: TaskView = requestedView && requestedView in TASK_VIEWS ? requestedView as TaskView : 'mine';
  const requestedFilter = params.show;
  const filter: TaskFilter | null = view !== 'done' && requestedFilter && requestedFilter in TASK_FILTERS
    ? requestedFilter as TaskFilter : null;
  const me = await getMe();
  const supabase = await createClient();
  const names = await peopleNames();
  let query = supabase.from('tasks')
    .select('id, ref, title, state, kind, due_at, owner_id, creator_id, project_id, priority, updated_at').limit(200);
  if (view === 'mine') {
    query = query.eq('owner_id', me.person.id).in('state', OPEN_TASK_STATES).order('due_at', { ascending: true, nullsFirst: false });
  } else if (view === 'sent') {
    query = query.eq('creator_id', me.person.id).neq('kind', 'personal')
      .in('state', ['draft', 'requested', ...OPEN_TASK_STATES]).order('updated_at', { ascending: false });
  } else if (view === 'team') {
    query = query.eq('kind', 'controlled').in('state', ['requested', ...OPEN_TASK_STATES])
      .order('due_at', { ascending: true, nullsFirst: false });
  } else {
    query = query.in('state', ['closed', 'declined', 'cancelled']).order('updated_at', { ascending: false });
  }
  const { data, error } = await query;
  if (error) throw new Error(error.message);

  const sourceRows = (data ?? []) as TaskRow[];
  const now = Date.now();
  const today = todayInCompanyTz();
  const owner = view === 'team' && params.owner && names.has(params.owner) ? params.owner : null;
  const matches = (task: TaskRow) => {
    if (owner && task.owner_id !== owner) return false;
    if (!filter) return true;
    if (filter === 'review') return task.state === 'review';
    if (filter === 'blocked') return task.state === 'blocked';
    if (!task.due_at || !WORKING_TASK_STATES.includes(task.state)) return false;
    return filter === 'overdue' ? Date.parse(task.due_at) < now : dayInCompanyTz(task.due_at) === today;
  };
  const rows = sourceRows.filter(matches);
  const groupOf = (task: TaskRow) => {
    if (view === 'done') return 'done';
    if (['draft', 'requested'].includes(task.state)) return 'before';
    if (!WORKING_TASK_STATES.includes(task.state)) return 'review';
    if (!task.due_at) return 'open';
    return Date.parse(task.due_at) < now ? 'late' : dayInCompanyTz(task.due_at) === today ? 'today' : 'later';
  };
  const groups = [
    ['late', 'Overdue'], ['today', 'Due today'], ['later', 'Coming up'], ['open', 'No due time'],
    ['review', 'In review or approved'], ['before', 'Not assigned yet'], ['done', 'Finished'],
  ].map(([key, title]) => ({ key, title, rows: rows.filter((task) => groupOf(task) === key) }))
    .filter((group) => group.rows.length);
  const able = view === 'mine' && !filter
    ? rows.filter((task) => ['assigned', 'ready', 'active', 'correction'].includes(task.state)) : [];
  const first = able.find((task) => groupOf(task) === 'late') ?? able.find((task) => task.state === 'correction') ?? able[0];
  return { me, names, view, filter, owner, rows, groups, first, firstIsLate: first ? groupOf(first) === 'late' : false };
}

export async function loadDecisionDesk(params: { view?: string; request?: string }): Promise<DecisionDeskModel> {
  const view = params.view === 'all' || params.view === 'closed' ? params.view : 'mine';
  const supabase = await createClient();
  const [dashboard, names, requestResult] = await Promise.all([
    read<{ decisions: DecisionGate[] }>('dashboard'), peopleNames(),
    supabase.from('approval_requests').select('id, requested_by, subject_type, subject_id').eq('state', 'open').limit(1000),
  ]);
  if (requestResult.error) throw new Error(requestResult.error.message);
  const requests = (requestResult.data ?? []) as Array<{ id: string; requested_by: string; subject_type: string; subject_id: string }>;
  const hrefs = decisionRequestMap(requests);
  const line = groupDecisionGates(
    dashboard.decisions,
    new Map(requests.map((request) => [request.id, names.get(request.requested_by) ?? 'a colleague'])),
    hrefs,
  );
  const mine = line.filter((item) => item.mine), others = line.filter((item) => !item.mine);
  let closed: ClosedDecision[] = [];
  if (view === 'closed') {
    const result = await supabase.from('approval_requests')
      .select('id, ref, title, state, action_code, requested_by, closed_at, subject_type, subject_id')
      .neq('state', 'open').order('closed_at', { ascending: false }).limit(100);
    if (result.error) throw new Error(result.error.message);
    closed = (result.data ?? []) as ClosedDecision[];
  }
  const asked = params.request && /^[0-9a-f]{8}-[0-9a-f-]{27}$/i.test(params.request) ? params.request : null;
  const current = asked ?? (view === 'all' ? line : mine)[0]?.id ?? null;
  const approval = current ? await read<Approval | null>('get_approval', { p_id: current }) : null;
  const next = !mine.some((item) => item.id === current) ? mine[0] : undefined;
  return {
    view, line, mine, others, closed, current, approval, next, names,
    requestAt: (id) => hrefs.get(id) ?? requestHref({ id }),
  };
}
