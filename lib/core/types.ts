import type { Me } from '@/lib/session';
import type { NextStepInfo } from '@/lib/types';
import type { RenewalsOverview } from '@/lib/renewals';
import type { Control } from '@/lib/rollout';

export type HomeNextItem = {
  kind: string; rank: number; type: string; id: string; ref: string | null; title: string; action: string;
  detail?: string | null; due_at?: string | null; since?: string | null; state?: string | null; overdue?: boolean;
};
export type HomeWaitingItem = { type: string; id: string; ref: string | null; title: string; state: string; since: string | null; waiting_on: string | null };
export type HomeException = {
  id: string; kind: string; summary: string; action_needed: string | null; subject_type: string | null;
  subject_id: string | null; subject_ref: string | null; opened_at: string; owner: string | null;
};
export type HomeWork = {
  next: HomeNextItem[]; waiting: HomeWaitingItem[]; unread: number;
  management: { exceptions: HomeException[]; unowned_processes: Array<{ id: string; name: string }> } | null;
};
export type HomeChange = {
  seq: number; at: string; actor: string | null; action: string; subject_type: string;
  subject_id: string; subject_ref: string | null; title: string | null;
};
export type HomeModel = { me: Me; work: HomeWork; brief: { changes: HomeChange[] }; requestAt: (id: string) => string };

export const TASK_VIEWS = { mine: 'Mine', sent: 'Sent by me', team: 'Team', done: 'Finished' } as const;
export type TaskView = keyof typeof TASK_VIEWS;
export const TASK_FILTERS = { overdue: 'Overdue', today: 'Due today', blocked: 'On hold', review: 'In review' } as const;
export type TaskFilter = keyof typeof TASK_FILTERS;
export type TaskRow = {
  id: string; ref: string; title: string; state: string; kind: string; due_at: string | null; owner_id: string | null;
  creator_id: string; project_id: string | null; priority: string | null; updated_at: string;
};
export type TaskGroup = { key: string; title: string; rows: TaskRow[] };
export type TaskListModel = {
  me: Me; names: Map<string, string>; view: TaskView; filter: TaskFilter | null; owner: string | null;
  rows: TaskRow[]; groups: TaskGroup[]; first: TaskRow | undefined; firstIsLate: boolean;
};

export type DecisionGate = {
  request_id: string; ref: string; title: string; action: string; requirement: string; label: string | null; state: string;
  opened_at: string | null; due_at: string | null; overdue: boolean | null; hold_reason: string | null;
  waiting_on: string | null; mine: boolean;
};
export type DecisionQueueItem = {
  id: string; href: string; ref: string; title: string; mine: boolean; held: boolean; overdue: boolean;
  due: string | null; opened: string | null; requester: string | null; steps: string[]; holders: string[];
};
export type ClosedDecision = {
  id: string; ref: string; title: string; state: string; action_code: string; requested_by: string;
  closed_at: string | null; subject_type: string; subject_id: string;
};
export type DecisionDeskModel = {
  view: 'mine' | 'all' | 'closed'; line: DecisionQueueItem[]; mine: DecisionQueueItem[];
  others: DecisionQueueItem[]; closed: ClosedDecision[]; current: string | null;
  approval: import('@/lib/types').Approval | null; next: DecisionQueueItem | undefined;
  names: Map<string, string>; requestAt: (id: string) => string;
};

export type DashboardProgress = { status: string; accepted_pct?: number; reason?: string } | null;
export type DashboardProject = {
  id: string; ref: string | null; name: string; stage: string; entry_route: string; paused: boolean;
  owner: string | null; mine: boolean; client: string | null; division: string | null;
  progress: DashboardProgress; planned_pct: number | null; next_step: NextStepInfo;
  open_tasks: number; overdue_tasks: number; blocked_tasks: number; pending_decisions: number;
  last_update: string | null; report_status: string | null;
};
export type DashboardAuthority = { name: string | null; basis: string | null; status: string; original: string | null } | null;
export type DashboardAttention = {
  kind: string; id: string; ref: string | null; title: string; reasons: string[]; holder: string | null;
  mine: boolean; action: string; since: string | null; late: boolean; project_ref: string | null;
  project_name: string | null; division: string | null;
};
export type DashboardReadModel = {
  scope: 'company' | 'division' | 'personal';
  projects: DashboardProject[];
  decisions: Array<{
    request_id: string; ref: string; title: string; action: string; requirement: string; label: string | null;
    state: string; opened_at: string | null; due_at: string | null; overdue: boolean | null;
    hold_reason: string | null; waiting_on: string | null; mine: boolean;
  }>;
  people: Array<{ person_id: string; name: string; division: string | null; open: number; overdue: number; blocked: number; to_acknowledge: number; in_review: number }> | null;
  intake_queue: Array<{ task_id: string; ref: string; title: string; since: string; requested_by: string | null; division: string | null }> | null;
  my_tasks: { open: number; overdue: number; due_today: number; in_review: number; blocked: number };
  scheduler: { last_success_at: string | null; stale: boolean; last_error: string | null } | null;
};
export type DashboardBriefReadModel = {
  as_of: string; authority: { tec: DashboardAuthority; fin: DashboardAuthority };
  attention: DashboardAttention[];
  coverage: Array<{ business_date: string; expected: number; produced: number; complete: number; missing: number; pending: number }>;
  changes: HomeChange[];
  commercial: Array<{
    project_id: string; ref: string | null; name: string; stage: string; currency: string | null;
    contract_value: number | null; preliminary_value: number | null; pursuit_allowance: number | null;
    pursuit_spend: number | null; pursuit_spend_confirmed: boolean;
  }> | null;
  overdue_work: { overdue: number; dated: number; undated: number } | null;
  task_split: { late: number; blocked: number; to_accept: number; working: number; review: number };
  my_records: {
    to_acknowledge: Array<{ document_id: string; ref: string; title: string; issue_ref: string; since: string }>;
    held: Array<{ ref: string; title: string; due: string | null; overdue: boolean | null }>;
  };
  distribution: { unacknowledged: number; recalls_open: number } | null;
};
export type DashboardModel = {
  me: Me;
  dashboard: DashboardReadModel;
  brief: DashboardBriefReadModel;
  renewals: RenewalsOverview;
  controls: Control[];
  requestAt: (id: string) => string;
};
