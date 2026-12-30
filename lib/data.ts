import 'server-only';
import { cache } from 'react';
import { createClient } from '@/lib/supabase/server';
import type { Option } from '@/components/action';

/** id → name for everyone in the staff directory. One query per request. */
export const peopleNames = cache(async (): Promise<Map<string, string>> => {
  const supabase = await createClient();
  const { data } = await supabase.from('people').select('id, full_name');
  return new Map((data ?? []).map((p) => [p.id as string, p.full_name as string]));
});

/** Projects the signed-in person can read and that can still receive work or records. */
export const projectOptions = cache(async (): Promise<Array<Option & { stage: string }>> => {
  const supabase = await createClient();
  const { data } = await supabase
    .from('projects')
    .select('id, ref, name, stage')
    .not('stage', 'in', '(draft,closed,unsuccessful)')
    .order('updated_at', { ascending: false })
    .limit(300);
  return (data ?? []).map((p) => ({ value: p.id as string, label: `${p.ref ?? ''} ${p.name}`.trim(), stage: p.stage as string }));
});

export const processOptions = cache(async (): Promise<Option[]> => {
  const supabase = await createClient();
  const { data } = await supabase.from('processes').select('id, name').eq('is_active', true).order('name');
  return (data ?? []).map((p) => ({ value: p.id as string, label: p.name as string }));
});

/**
 * Registered records that can be cited as evidence for work in this project or process.
 * Value format: "<document_id>|<revision_id>" (the exact revision is what gets linked).
 */
export async function evidenceOptions(scope: { projectId?: string | null; processId?: string | null }): Promise<Option[]> {
  const supabase = await createClient();
  let q = supabase
    .from('documents')
    .select('id, ref, title, filing_class_code, current_revision_id, created_at')
    .eq('status', 'active')
    .not('current_revision_id', 'is', null)
    .order('created_at', { ascending: false })
    .limit(80);
  if (scope.projectId) q = q.eq('project_id', scope.projectId);
  else if (scope.processId) q = q.eq('process_id', scope.processId);
  else q = q.is('project_id', null);
  const { data } = await q;
  return (data ?? []).map((d) => ({
    value: `${d.id}|${d.current_revision_id}`,
    label: `${d.ref} · ${d.title} (${String(d.filing_class_code).replace('FILE.', '')})`,
  }));
}

/** Filing classes for a scope: a project in proposal or active stages, or company records. */
export async function filingClassOptions(kind: 'proposal' | 'active' | 'company' | 'project'): Promise<Option[]> {
  const supabase = await createClient();
  let q = supabase.from('filing_classes').select('code, short_code, label, scope_kind').order('code');
  q = kind === 'project' ? q.in('scope_kind', ['proposal', 'active']) : q.eq('scope_kind', kind);
  const { data } = await q;
  return (data ?? []).map((c) => ({ value: c.code as string, label: `${c.short_code} · ${c.label}` }));
}

export function projectStageScope(stage: string | null | undefined): 'proposal' | 'active' {
  return stage && ['draft', 'intake', 'pursuit', 'submitted', 'awarded', 'unsuccessful'].includes(stage) ? 'proposal' : 'active';
}

/** Which of these records the signed-in person may open. A link is offered only for those. */
export async function readableDocuments(ids: Array<string | null | undefined>): Promise<Set<string>> {
  const wanted = [...new Set(ids.filter((x): x is string => Boolean(x)))];
  if (!wanted.length) return new Set();
  const supabase = await createClient();
  const { data } = await supabase.from('documents').select('id').in('id', wanted);
  return new Set((data ?? []).map((d) => d.id as string));
}

/** Which of these records row rules let the signed-in person open. */
export async function readableIds(table: 'tasks' | 'projects' | 'inspections' | 'defects' | 'submittals', ids: Array<string | null | undefined>): Promise<Set<string>> {
  const wanted = [...new Set(ids.filter((x): x is string => Boolean(x)))];
  if (!wanted.length) return new Set();
  const supabase = await createClient();
  const { data } = await supabase.from(table).select('id').in('id', wanted);
  return new Set((data ?? []).map((d) => d.id as string));
}

/** Which office cases of a queue this reader may open. A report can name more than its reader may read. */
export async function readableOffice(items: Array<{ type?: string; task_id: string }> | null | undefined): Promise<string[]> {
  const ids = (items ?? []).filter((x) => x.type === 'office_case').map((x) => x.task_id);
  if (!ids.length) return [];
  const { data } = await (await createClient()).rpc('office_readable', { p_ids: ids });
  return (data as string[] | null) ?? [];
}

const LINKED_TABLES: Record<string, { table: string; word: string }> = {
  defect: { table: 'defects', word: 'Defect' }, inspection: { table: 'inspections', word: 'Inspection' }, submittal: { table: 'submittals', word: 'Model' },
  renewal: { table: 'renewals', word: 'Renewal' }, form_record: { table: 'form_records', word: 'Form' },
  stock_item: { table: 'stock_items', word: 'Stock item' }, stock_batch: { table: 'stock_batches', word: 'Unit in stock' }, stock_supply: { table: 'stock_supplies', word: 'Delivery' }, stock_transfer: { table: 'stock_transfers', word: 'Transfer' },
};

const BUYING_WORDS: Record<string, string> = {
  buy_need: 'Purchase request', buy_offer: 'Supplier offer', buy_extract: 'Technical pages of an offer', buy_order: 'Purchase order', buy_change: 'Change of an order', buy_inspection: 'Factory inspection', buy_shipment: 'Shipment', buy_charge: 'Shipment charge',
  buy_payee: 'Supplier payment details', buy_payment: 'Payment', buy_settlement: 'Expense', buy_invoice: 'Supplier invoice', buy_credit: 'Supplier credit', buy_case: 'Supplier problem', buy_budget: 'Budget line',
};

const CONTRACT_WORDS: Record<string, string> = {
  com_contract: 'Contract', com_amendment: 'Contract amendment', com_event: 'Instruction or delay', com_clock: 'Contract deadline', com_notice: 'Notice', com_measure: 'Measurement of a change', com_value: 'Value of a change', com_offer: 'Submission to the client', com_reply: 'Answer of the client', com_claim: 'Claim', com_source: 'Cost record',
  com_permit: 'Permission for changed work', com_cert: 'Payment certificate', com_receipt: 'Client payment', com_security: 'Guarantee, retention or duty', com_settlement: 'Settlement', com_final: 'Final account',
};

const GROWTH_WORDS: Record<string, string> = {
  ex_record: 'Optional function', ex_unit: 'Workshop or business unit', ws_definition: 'Product definition', ws_order: 'Production order', sw_release: 'Software release', cu_customer: 'Customer', ev_event: 'Event', bd_listing: 'Bidding lot', es_unit: 'Unit in a building', sp_zone: 'Smart Space',
};

/** Names for records a document is evidence for. `open` is false when row rules keep the record itself closed. */
export async function linkedRecords(links: Array<{ entity_type: string; entity_id: string }>): Promise<Map<string, { text: string; open: boolean }>> {
  const supabase = await createClient();
  const out = new Map<string, { text: string; open: boolean }>();
  await Promise.all(Object.entries(LINKED_TABLES).map(async ([type, { table, word }]) => {
    const ids = [...new Set(links.filter((l) => l.entity_type === type).map((l) => l.entity_id))];
    if (!ids.length) return;
    const { data } = await supabase.from(table).select('id, ref').in('id', ids);
    const refs = new Map((data ?? []).map((d) => [d.id as string, d.ref as string]));
    for (const id of ids) out.set(id, { text: refs.has(id) ? `${word} ${refs.get(id)}` : word, open: refs.has(id) });
  }));
  // purchasing tables are closed to direct reads: the database says which page shows the record, if any
  await Promise.all(links.filter((l) => l.entity_type.startsWith('buy_')).map(async (l) => {
    const { data } = await supabase.rpc('buy_page', { p_type: l.entity_type === 'buy_extract' ? 'buy_offer' : l.entity_type, p_id: l.entity_id });
    out.set(l.entity_id, { text: BUYING_WORDS[l.entity_type] ?? 'Purchase', open: Boolean(data) });
  }));
  await Promise.all(links.filter((l) => l.entity_type.startsWith('com_')).map(async (l) => {
    const { data } = await supabase.rpc('com_page', { p_type: l.entity_type, p_id: l.entity_id });
    out.set(l.entity_id, { text: CONTRACT_WORDS[l.entity_type] ?? 'Contract', open: Boolean(data) });
  }));
  await Promise.all(links.filter((l) => GROWTH_WORDS[l.entity_type]).map(async (l) => {
    const { data } = await supabase.rpc('growth_page', { p_type: l.entity_type, p_id: l.entity_id });
    out.set(l.entity_id, { text: GROWTH_WORDS[l.entity_type], open: Boolean(data) });
  }));
  return out;
}

export type ProjectChoices = { documents: Option[]; activities: Array<Option & { package_id: string; open: boolean }>; requirements: Option[]; submittals: Option[]; packages: Option[] };

/** What the technical forms of one project offer to choose from. Row rules decide what each person sees. */
export const projectChoices = cache(async (projectId: string): Promise<ProjectChoices> => {
  const supabase = await createClient();
  const [docs, acts, reqs, subs, packs] = await Promise.all([
    supabase.from('documents').select('id, ref, title, filing_class_code').eq('project_id', projectId).eq('status', 'active').order('created_at', { ascending: false }).limit(300),
    supabase.from('activities').select('id, code, name, package_id, state').eq('project_id', projectId).neq('state', 'cancelled').order('code'),
    supabase.from('requirements').select('id, ref, wording').eq('project_id', projectId).neq('state', 'withdrawn').order('ref'),
    supabase.from('submittals').select('id, ref, manufacturer, model').eq('project_id', projectId).in('state', ['draft', 'returned', 'review', 'approved']).order('ref'),
    supabase.from('work_packages').select('id, code, name').eq('project_id', projectId).neq('state', 'cancelled').order('code'),
  ]);
  return {
    documents: (docs.data ?? []).map((d) => ({ value: d.id as string, label: `${d.ref} · ${d.title} (${String(d.filing_class_code).replace('FILE.', '')})` })),
    activities: (acts.data ?? []).map((a) => ({ value: a.id as string, label: `${a.code} ${a.name}`, package_id: a.package_id as string, open: a.state !== 'complete' })),
    requirements: (reqs.data ?? []).map((r) => ({ value: r.id as string, label: `${r.ref} ${String(r.wording).slice(0, 60)}` })),
    submittals: (subs.data ?? []).map((x) => ({ value: x.id as string, label: `${x.ref} ${x.manufacturer} ${x.model}` })),
    packages: (packs.data ?? []).map((w) => ({ value: w.id as string, label: `${w.code} ${w.name}` })),
  };
});
