import 'server-only';

import { createClient } from '@/lib/supabase/server';
import { getMe, read } from '@/lib/session';
import { peopleNames } from '@/lib/data';
import type { CardFigures } from '@/components/projects/card';
import type { BuyingOverview } from '@/lib/buying';
import type { ContractsOverview } from '@/lib/contracts';
import type { Brief, Home, PersonRow } from '@/lib/office';
import type { Overview as StockOverview } from '@/lib/stock';
import type { Corrections, ReportsHome } from '@/lib/core/workspace-types';

export type ProjectListRow = {
  id: string; ref: string | null; name: string; stage: string; entry_route: string; is_paused: boolean; pm_id: string | null;
  creator_id: string; client_name: string | null; duplicate_state: string | null; pause_reason: string | null; updated_at: string; bid_deadline: string | null;
};

export type ProjectListModel = {
  me: Awaited<ReturnType<typeof getMe>>;
  names: Map<string, string>;
  rows: ProjectListRow[];
  figures: Map<string, CardFigures>;
};

export type DocumentListRow = {
  id: string; ref: string; title: string; filing_class_code: string; access_class: string; status: string; project_id: string | null;
  current_revision_id: string | null; created_at: string; owner_id: string; filing_classes: { label: string } | null;
};

export type DocumentAckRow = { recipientId: string; document_id: string; ref: string; purpose: string; status: string };

export type DocumentsListModel = {
  me: Awaited<ReturnType<typeof getMe>>;
  view: 'all' | 'mine' | 'ack' | 'archived';
  q: string;
  loaded: DocumentListRow[];
  rows: DocumentListRow[];
  ackRows: DocumentAckRow[];
  classes: Array<[string, string]>;
  chosen: string | null;
  unfinished: DocumentListRow | undefined;
  projectRef: Map<string, string>;
};

export type ReportLogRow = {
  id: string; ref: string; project_id: string | null; process_id: string | null; report_date: string; author_id: string;
  state: string; is_late: boolean; no_activity: boolean; work_done: string | null;
};

export type ReportLogsModel = {
  names: Map<string, string>;
  rows: ReportLogRow[];
  scope: Map<string, string>;
};

export async function loadProjectList(view = 'ongoing'): Promise<ProjectListModel> {
  const [me, names, result] = await Promise.all([
    getMe(),
    peopleNames(),
    (async () => {
      const supabase = await createClient();
      return supabase.from('projects')
        .select('id, ref, name, stage, entry_route, is_paused, pm_id, creator_id, client_name, duplicate_state, pause_reason, updated_at, bid_deadline')
        .order('updated_at', { ascending: false }).limit(500);
    })(),
  ]);
  if (result.error) throw new Error(result.error.message);
  const rows = (result.data ?? []) as ProjectListRow[];
  const dashboard = view === 'history' || !rows.length ? { projects: [] as CardFigures[] } : await read<{ projects: CardFigures[] }>('dashboard');
  return { me, names, rows, figures: new Map(dashboard.projects.map((x) => [x.id, x])) };
}

export async function loadDocumentsList(params: { q?: string; view?: string; class?: string; all?: string }): Promise<DocumentsListModel> {
  const me = await getMe();
  const view = params.view === 'mine' || params.view === 'ack' || params.view === 'archived' ? params.view : 'all';
  const q = (params.q ?? '').trim().slice(0, 80);
  const supabase = await createClient();

  const { data: pendingAck } = await supabase
    .from('document_issue_recipients')
    .select('id, issue_id, document_issues!inner(document_id, ref, purpose, status)')
    .eq('person_id', me.person.id).is('acknowledged_at', null).eq('ack_required', true).limit(100);
  const ackRows = (pendingAck ?? []).map((r) => {
    const issue = (Array.isArray(r.document_issues) ? r.document_issues[0] : r.document_issues) as { document_id: string; ref: string; purpose: string; status: string };
    return { recipientId: r.id as string, ...issue };
  }).filter((r) => r.status === 'current') as DocumentAckRow[];

  let query = supabase
    .from('documents')
    .select('id, ref, title, filing_class_code, access_class, status, project_id, current_revision_id, created_at, owner_id, filing_classes(label)')
    .order('created_at', { ascending: false }).limit(150);
  query = view === 'archived' ? query.eq('status', 'archived') : query.eq('status', 'active');
  if (view === 'mine') query = query.eq('owner_id', me.person.id);
  if (view === 'ack') query = query.in('id', ackRows.length ? ackRows.map((r) => r.document_id) : ['00000000-0000-0000-0000-000000000000']);
  if (q) {
    const safe = q.replace(/[%,()]/g, ' ');
    query = query.or(`title.ilike.%${safe}%,ref.ilike.%${safe}%`);
  }
  const { data, error } = await query;
  if (error) throw new Error(error.message);
  const loaded = (data ?? []) as unknown as DocumentListRow[];
  const short = (code: string) => code.replace('FILE.', '');
  const classes = [...new Map(loaded.map((r) => [short(r.filing_class_code), r.filing_classes?.label ?? ''])).entries()]
    .sort(([a], [b]) => a.localeCompare(b, 'en', { numeric: true }));
  const chosen = classes.some(([c]) => c === params.class) ? params.class! : null;
  const rows = chosen ? loaded.filter((r) => short(r.filing_class_code) === chosen) : loaded;
  const unfinished = view === 'all' && !q && !chosen ? loaded.filter((r) => r.owner_id === me.person.id && !r.current_revision_id).at(-1) : undefined;
  const projectIds = [...new Set(rows.map((r) => r.project_id).filter(Boolean))] as string[];
  const { data: projects } = projectIds.length ? await supabase.from('projects').select('id, ref').in('id', projectIds) : { data: [] };
  const projectRef = new Map((projects ?? []).map((p) => [p.id as string, p.ref as string]));
  return { me, view, q, loaded, rows, ackRows, classes, chosen, unfinished, projectRef };
}

export async function loadBuyingOverview(view: string): Promise<BuyingOverview | null> {
  return read<BuyingOverview | null>('buying_overview', { p_view: view });
}

export async function loadStockOverview(view: string): Promise<StockOverview | null> {
  return read<StockOverview | null>('stock_overview', { p_view: view });
}

export async function loadContractsOverview(view: string): Promise<ContractsOverview | null> {
  return read<ContractsOverview | null>('contracts_overview', { p_view: view });
}

export async function loadOfficeWorkspace(view: string, kind: string | null, closed: boolean) {
  const [me, home] = await Promise.all([getMe(), read<Home>('office_home')]);
  const kinds = view === 'leave' ? ['leave'] : view === 'services' ? ['supplies', 'support', 'errand', 'travel', 'duty']
    : view === 'letters' ? ['letter_in', 'letter_out', 'notice']
      : view === 'meetings' ? ['meeting']
        : view === 'people' ? ['hiring', 'onboarding', 'probation', 'transfer', 'departure', 'correction'] : [];
  const [rows, staff] = await Promise.all([
    view === 'now' ? Promise.resolve([] as Brief[]) : loadOfficeList(kind ? [kind] : kinds, closed),
    view === 'people' ? loadOfficePeople() : Promise.resolve([] as PersonRow[]),
  ]);
  return { me, home, rows, staff };
}

export async function loadOfficeList(kinds: string[], closed = false): Promise<Brief[]> {
  return read<Brief[]>('office_list', { p_kinds: kinds, p_closed: closed });
}

export async function loadOfficePeople(): Promise<PersonRow[]> {
  return read<PersonRow[]>('office_people');
}

export async function loadReportsHome(date: string | null): Promise<ReportsHome> {
  return read<ReportsHome>('reports_home', { p_date: date });
}

export async function loadReportCorrections(): Promise<Corrections> {
  return read<Corrections>('report_corrections_page');
}

export async function loadReportLogs(): Promise<ReportLogsModel> {
  await getMe();
  const [names, result] = await Promise.all([
    peopleNames(),
    (async () => {
      const supabase = await createClient();
      return Promise.all([
        supabase.from('daily_logs').select('id, ref, project_id, process_id, report_date, author_id, state, is_late, no_activity, work_done, received_at').order('received_at', { ascending: false }).limit(80),
        supabase.from('projects').select('id, ref, name'),
        supabase.from('processes').select('id, name'),
      ]);
    })(),
  ]);
  const [{ data: logs }, { data: projects }, { data: processes }] = result;
  const scope = new Map<string, string>([
    ...(projects ?? []).map((p) => [p.id as string, `${p.ref ?? ''} ${p.name}`.trim()] as [string, string]),
    ...(processes ?? []).map((p) => [p.id as string, p.name as string] as [string, string]),
  ]);
  return { names, rows: (logs ?? []) as ReportLogRow[], scope };
}

