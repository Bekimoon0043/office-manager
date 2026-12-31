import Link from 'next/link';
import { notFound } from 'next/navigation';
import { CalendarPlus, Check, ClipboardList, Hammer, Minus, Package as Box, PenLine, ShoppingCart } from 'lucide-react';
import { getMe } from '@/lib/session';
import { read } from '@/lib/core/queries';
import { createClient } from '@/lib/supabase/server';
import { openRequestHrefs } from '@/lib/decisions';
import { peopleNames, readableDocuments } from '@/lib/data';
import { fmtDate, fmtDateTime, fmtMoney, fmtNumber, todayInCompanyTz } from '@/lib/format';
import { BASIS_LABELS, ENTRY_ROUTES } from '@/lib/labels';
import type { HistoryEvent, NextStepInfo } from '@/lib/types';
import { Action, type FieldSpec, type Option } from '@/components/action';
import { ProgressTrend, type ProgressPoint } from '@/components/charts';
import { History } from '@/components/decision';
import { EvidencePreview } from '@/components/evidence';
import { Expandable } from '@/components/motion/expandable';
import { Hero, HeroProgress, StepCard } from '@/components/projects/hero';
import { Journey } from '@/components/projects/journey';
import { divide, OtherActions } from '@/components/buying/steps';
import { AreaTiles, BlockRow, Meter, type Block } from '@/components/projects/parts';
import { journey } from '@/components/projects/stages';
import { Button } from '@/components/ui/button';
import { Badge, Empty, Facts, Row, RowLink, Section, Split, StateBadge } from '@/components/ui/display';

export const metadata = { title: 'Project' };

type Holder = { name: string | null; basis: string | null; status: string; original: string | null } | null;
type Package = {
  id: string; code: string; name: string; measurement: 'quantity' | 'milestone'; unit: string | null; baseline_quantity: number | null;
  weight: number; accepted_quantity: number; accepted_fraction: number | null; state: string; planned_start: string | null;
  planned_finish: string | null; owner_id: string | null; owner_name: string | null; reviewer_id: string | null; reviewer_name: string | null;
  fraction: number | null; open_tasks: number; location: string | null; deliverable: string | null; acceptance_checklist: string | null;
};
type ReadinessItem = { rule: string; class_code: string; label: string; kind: string; satisfied_by: string; note: string | null; satisfied: boolean };

type ProjectDetail = {
  project: {
    id: string; ref: string | null; name: string; stage: string; version: number; entry_route: string; is_paused: boolean;
    pause_reason: string | null; purpose: string | null; intended_result: string | null; client_name: string | null;
    site_location: string | null; source: string | null; external_contract_ref: string | null; deliverables: string | null;
    urgency: string | null; next_required_date: string | null; bid_deadline: string | null; effort_limit: string | null;
    submission_no: number; duplicate_state: string | null; duplicate_resolution: string | null; outcome: string | null;
    outcome_reason: string | null; pm_id: string | null; owner_name: string | null; creator_name: string | null;
    sponsor_name: string | null; residual_owner_name: string | null; lead_division: string | null; contributing_divisions: string[];
    related_project: { id: string; ref: string; name: string } | null; delivery_profile: string[]; intake_at: string | null;
    activated_at: string | null; closed_at: string | null; view: string;
  };
  next: NextStepInfo;
  authority: { tec: Holder; fin: Holder };
  commercial: {
    currency: string | null; preliminary_value: number | null; likely_expenses: number | null; pursuit_allowance: number | null;
    pursuit_spend: number | null; contract_value: number | null; funding_needed: boolean;
  } | null;
  commercial_visible: boolean;
  agreement: {
    id: string; agreement_ref: string; agreement_date: string | null; counterparty: string; effective_date: string | null; state: string;
    document_id: string; document_ref: string | null;
    checks: Array<{ id: string; check: string; requirement: string; result: string; notes: string | null; verified_by: string | null; verified_at: string | null; can_verify: boolean }>;
  } | null;
  duplicates: Array<{ id: string; ref: string; name: string; stage: string; client: string | null; site: string | null; exact_contract: boolean }> | null;
  progress: { status: string; accepted_pct?: number; reason?: string; planned_pct: number | null; baseline_revision: number | null };
  packages: Package[];
  readiness: Record<string, ReadinessItem[]>;
  evidence_enforcement: string;
  approvals: Array<{ id: string; ref: string; action_code: string; title: string; state: string; requested_at: string; requested_by: string | null; waiting_on: string | null }>;
  team: Array<{ person_id: string; name: string; role: string }>;
  task_summary: { open: number; overdue: number; blocked: number; in_review: number; closed: number };
  history: HistoryEvent[];
  can: Record<string, boolean>;
};

const GATE_NAMES: Record<string, string> = {
  G02: 'Accept pursuit', G03: 'Submit the offer', G06: 'Activate the job', G07: 'Activate the job', G08: 'Start the internal initiative',
  G10: 'Start execution', G11: 'Begin testing', G13: 'Hand over', G14: 'Close the project',
};
const CHECK_NAMES: Record<string, string> = {
  identity: 'Parties, signatures and dates', technical: 'Scope and technical terms', commercial: 'Price and commercial terms', time_duties: 'Dates and duties',
};
const STOP_OUTCOMES: Option[] = [
  { value: 'lost', label: 'Lost to another bidder' }, { value: 'declined', label: 'Luxurycon declined' },
  { value: 'withdrawn', label: 'Client withdrew' }, { value: 'cancelled', label: 'Cancelled' },
];

function holderLine(h: Holder) {
  if (!h || h.status !== 'ok' || !h.name) return <span className="font-semibold text-danger">No eligible holder. Management must assign one.</span>;
  return (
    <>
      {h.name}
      <span className="text-muted">
        {' '}· {BASIS_LABELS[h.basis ?? ''] ?? h.basis}
        {h.original && h.original !== h.name ? `, acting for ${h.original}` : ''}
      </span>
    </>
  );
}

/** decisions that a stage change waits for; any other open decision is only shown */
const STAGE_DECISIONS = ['P02', 'P03', 'P04', 'E05', 'E12', 'P12'];
/** A long list shows its first rows; the others open in place. */
function fold(rows: React.ReactNode[], what: string, shown = 8) {
  if (rows.length <= shown + 2) return rows;
  return <>{rows.slice(0, shown)}<Expandable summary={<span className="font-semibold">{rows.length - shown} more {what}</span>}><div className="-mx-4 -mt-1 -mb-4 border-t border-rule sm:-mx-5 [&>:last-child]:border-b-0">{rows.slice(shown)}</div></Expandable></>;
}
const lower = (t: string) => t[0].toLowerCase() + t.slice(1);

export default async function ProjectPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const me = await getMe();
  const data = await read<ProjectDetail | null>('get_project', { p_id: id });
  if (!data) notFound();
  const { project: p, can } = data;
  const base = { project_id: p.id, expected_version: p.version };
  const supabase = await createClient();
  const names = await peopleNames();
  const [{ data: docs }, { data: tasks }] = await Promise.all([
    supabase.from('documents').select('id, ref, title, filing_class_code, current_revision_id, created_at').eq('project_id', p.id).eq('status', 'active')
      .order('created_at', { ascending: false }).limit(60),
    supabase.from('tasks').select('id, ref, title, state, owner_id, due_at, work_package_id').eq('project_id', p.id)
      .in('state', ['requested', 'assigned', 'ready', 'active', 'blocked', 'review', 'correction', 'approved']).order('due_at', { ascending: true }).limit(40),
  ]);
  const agreementOpen = data.agreement ? (await readableDocuments([data.agreement.document_id])).has(data.agreement.document_id) : false;
  const trend = ['executing', 'testing', 'aftercare', 'closed'].includes(p.stage) ? await read<ProgressPoint[] | null>('project_progress_history', { p_project: p.id }) : null;
  const records = docs ?? [];
  const openTasks = tasks ?? [];
  const decideAt = data.approvals.some((a) => a.state === 'open') ? await openRequestHrefs() : (x: string) => `/approvals/${x}`;
  const now = Date.now();
  const mine = Boolean(data.next.holder_names?.includes(me.person.name));
  const revisionOptions: Option[] = records.filter((d) => d.current_revision_id)
    .map((d) => ({ value: d.current_revision_id as string, label: `${d.ref} · ${d.title} (${String(d.filing_class_code).replace('FILE.', '')})` }));
  const weightTotal = data.packages.filter((w) => w.state !== 'cancelled').reduce((s, w) => s + Number(w.weight), 0);
  const started = ['mobilizing', 'executing', 'testing', 'aftercare', 'closed', 'terminated'].includes(p.stage);
  const needed = Object.entries(data.readiness).filter(([, items]) => items.length > 0);
  // evidence that is missing for the next stage is said in the panel, next to the action it affects
  const gaps = needed.map(([gate, items]) => ({ gate, items: items.filter((i) => i.kind === 'required' && !i.satisfied) })).filter((g) => g.items.length > 0);
  // one way to count the records of a stage, in the panel and in the list
  const filedOf = (items: typeof needed[number][1]) => {
    const open = items.filter((i) => i.kind === 'required' && !i.satisfied).length;
    return `${items.filter((i) => i.satisfied).length} of ${items.length} records filed${open ? `, ${open} required now` : ''}`;
  };
  const missing = gaps.reduce((n, g) => n + g.items.length, 0);
  const decide = data.approvals.find((a) => a.state === 'open' && a.waiting_on?.includes(me.person.name));
  const others = data.approvals.filter((a) => a.state === 'open' && a.id !== decide?.id);
  const checks = (data.agreement?.checks ?? []).filter((c) => c.can_verify && c.result !== 'ok');
  const said = data.next.text?.replace(/ \([A-Z]\d+\)/g, '') ?? null;
  const testGap = can.begin_testing && missing > 0;
  const step = decide ? `Decide: ${decide.title}.`
    : checks.length ? `Verify the signed agreement: ${checks.map((c) => (CHECK_NAMES[c.check] ?? c.check).toLowerCase()).join(', ')}.`
      : mine && testGap ? `Deliver the released packages and file the ${missing} required ${missing === 1 ? 'record' : 'records'}. Then begin testing.` : said;
  const toPackages = mine && !decide && /^(Define|Release)/.test(said ?? '') && started;
  const toRecords = mine && !decide && (testGap || /^File the records/.test(said ?? ''));
  // one main button: the one that does what the sentence says
  const main = decide || checks.length || toPackages || toRecords || !mine ? 'secondary' : 'primary';
  const today = todayInCompanyTz();
  const enforced = data.evidence_enforcement === 'enforce';
  const addRecord = (cls?: string) => `/documents/new?project=${p.id}${cls ? `&class=${cls}` : ''}`;
  const packagesLink = <Button asChild size="sm" variant="secondary"><a href="#packages">Go to the packages</a></Button>;
  // everything recorded that stands before the next stage, with the button that deals with it
  const blocks: Block[] = [
    p.is_paused && { key: 'pause', kind: 'stop', hard: true, text: 'This project is paused', note: p.pause_reason ?? 'Work is on hold until management resumes it.' },
    p.duplicate_state === 'review' && { key: 'duplicate', kind: 'check', hard: true, text: 'Possible duplicate', note: 'Another project has the same client and site, or the same agreement reference. Management decides whether this is separate work, linked work or the same account.' },
    ...data.approvals.filter((a) => a.state === 'open').map((a) => ({ key: a.id, kind: 'decision', hard: STAGE_DECISIONS.includes(a.action_code), text: a.title, note: a.waiting_on ? `Waiting on ${a.waiting_on}` : 'A decision is open', action: <Button asChild size="sm" variant="secondary"><Link href={decideAt(a.id)}>Open the decision</Link></Button> })),
    ...(data.agreement?.checks ?? []).filter((c) => c.result !== 'ok').map((c) => ({ key: c.id, kind: 'check', hard: true, text: `Signed agreement: ${lower(CHECK_NAMES[c.check] ?? c.check)}`, note: c.result === 'deviation' ? 'A deviation was found' : 'Not verified yet', action: <Button asChild size="sm" variant="secondary"><a href="#agreement">Go to the checks</a></Button> })),
    p.stage === 'mobilizing' && weightTotal !== 100 && { key: 'weights', kind: 'hold', hard: true, text: `Package weights total ${fmtNumber(weightTotal, 2)}%`, note: 'They must total 100% before execution starts.', action: packagesLink },
    p.stage === 'mobilizing' && !data.packages.some((w) => w.state === 'released') && { key: 'release', kind: 'hold', hard: true, text: 'No work package is released', note: 'One package must be released before execution starts.', action: packagesLink },
    ...gaps.flatMap((g) => g.items.map((i) => ({ key: `${g.gate}-${i.rule}-${i.class_code}`, kind: 'record', hard: enforced, text: i.label, note: `Record missing. Needed to ${lower(GATE_NAMES[g.gate] ?? g.gate)}.`, action: p.stage !== 'draft' ? <Button asChild size="sm" variant="secondary"><Link href={addRecord(i.class_code)} aria-label={`Add record: ${i.label}`}>Add record</Link></Button> : undefined }))),
    ...openTasks.filter((t) => t.state === 'blocked').map((t) => ({ key: t.id, kind: 'hold', text: t.title, note: `Work on hold · ${t.owner_id ? names.get(t.owner_id) ?? 'Assigned' : 'No owner yet'}`, action: <Button asChild size="sm" variant="secondary"><Link href={`/tasks/${t.id}`} aria-label={`Open task: ${t.title}`}>Open task</Link></Button> })),
  ].filter(Boolean) as Block[];
  const blockTitle = blocks.some((b) => b.hard) ? 'What blocks the next stage' : 'Open before the next stage';
  const SHOWN = 5;

  const parts = ([
    blocks.length > 0 && ['blocks', blockTitle],
    started && ['progress', 'Progress'],
    ...needed.map(([gate]) => [`needed-${gate}`, `Needed to: ${GATE_NAMES[gate] ?? gate}`]),
    data.agreement && ['agreement', 'Signed agreement'],
    started && ['packages', 'Work packages'],
    ['work', 'Open work'],
    data.approvals.length > 0 && ['decisions', 'Decisions'],
    ['records', 'Records'], ['details', 'Project'], ['history', 'History'],
  ] as Array<[string, string] | false | null>).filter((x): x is [string, string] => Boolean(x));

  const packageFields = (w?: Package): FieldSpec[] => [
    { name: 'code', label: 'Code', required: true, defaultValue: w?.code ?? '', help: 'Short and unique in this project, for example WP1.' },
    { name: 'name', label: 'Name', required: true, defaultValue: w?.name ?? '' },
    { name: 'deliverable', label: 'Deliverable', type: 'textarea', defaultValue: w?.deliverable ?? '' },
    { name: 'acceptance_checklist', label: 'Acceptance checklist', type: 'textarea', defaultValue: w?.acceptance_checklist ?? '' },
    { name: 'weight', label: 'Weight in the project (%)', type: 'number', required: true, defaultValue: w ? String(w.weight) : '', help: 'All packages together must total 100%.' },
    { name: 'measurement', label: 'Progress is measured by', type: 'select', required: true, defaultValue: w?.measurement ?? 'quantity', options: [{ value: 'quantity', label: 'Accepted quantity' }, { value: 'milestone', label: 'Verified milestone completion' }] },
    { name: 'unit', label: 'Unit', defaultValue: w?.unit ?? '', showIf: { field: 'measurement', equals: 'quantity' } },
    { name: 'baseline_quantity', label: 'Baseline quantity', type: 'number', defaultValue: w?.baseline_quantity != null ? String(w.baseline_quantity) : '', showIf: { field: 'measurement', equals: 'quantity' } },
    { name: 'owner_id', label: 'Package owner', type: 'person', defaultValue: w?.owner_id ?? '' },
    { name: 'reviewer_id', label: 'Reviewer', type: 'person', defaultValue: w?.reviewer_id ?? '' },
    { name: 'planned_start', label: 'Planned start', type: 'date', defaultValue: w?.planned_start ?? '' },
    { name: 'planned_finish', label: 'Planned finish', type: 'date', defaultValue: w?.planned_finish ?? '' },
    { name: 'location', label: 'Location', defaultValue: w?.location ?? '' },
  ];

  const acceptedText = (w: Package) => w.measurement === 'quantity' ? `${fmtNumber(w.accepted_quantity, 2)} / ${w.baseline_quantity != null ? fmtNumber(w.baseline_quantity, 2) : 'not set'} ${w.unit ?? ''}` : `${fmtNumber((w.accepted_fraction ?? 0) * 100, 1)}%`;
  const packageState = (w: Package) => <Badge tone={w.state === 'released' ? 'info' : w.state === 'complete' ? 'ok' : w.state === 'cancelled' ? 'neutral' : 'warn'}>{w.state === 'planned' ? 'Not released' : w.state[0].toUpperCase() + w.state.slice(1)}</Badge>;
  const release = (w: Package) => <Action label="Release" operation="package.release" base={{ package_id: w.id }} size="sm" title={`Release ${w.code} for work`} description="Work can be assigned in a released package only." fields={[{ name: 'readiness_note', label: 'Why it is ready', type: 'textarea', required: true, help: 'Site access, drawings, materials, people.' }]} />;
  const decisions = data.approvals.length ? (
          <Section id="decisions" title="Decisions" count={data.approvals.length} className="scroll-mt-20">
            {data.approvals.map((a) => (
              <RowLink
                key={a.id} href={decideAt(a.id)} refText={`${a.ref} · ${a.action_code}`} title={a.title}
                meta={<><span>Requested by {a.requested_by ?? 'the platform'} · {fmtDateTime(a.requested_at)}</span>{a.waiting_on ? <span>Waiting on {a.waiting_on}</span> : null}</>}
                right={<StateBadge kind="approval" state={a.state} />}
              />
            ))}
          </Section>
        ) : null;
  const agreement = data.agreement ? (
          <Section id="agreement" title="Signed agreement" className="scroll-mt-20" action={<Badge tone={data.agreement.state === 'verified' ? 'ok' : 'warn'}>{data.agreement.state === 'verified' ? 'Verified' : 'Verification pending'}</Badge>}>
            <Facts className="border-b border-rule" items={[
              ['Reference', data.agreement.agreement_ref],
              ['Counterparty', data.agreement.counterparty],
              ['Signed', fmtDate(data.agreement.agreement_date)],
              ['Effective', fmtDate(data.agreement.effective_date)],
              ['Record', agreementOpen ? <Link key="d" className="font-medium underline underline-offset-4" href={`/documents/${data.agreement.document_id}`}>{data.agreement.document_ref}</Link> : <span key="d">{data.agreement.document_ref} <span className="text-muted">(restricted)</span></span>],
            ]} />
            <ul>
              {data.agreement.checks.map((c) => (
                <Row as="li" key={c.id} className="flex flex-wrap items-center gap-3">
                  <span className="min-w-0 flex-1">
                    <span className="font-semibold">{CHECK_NAMES[c.check] ?? c.check}</span>
                    <span className="block text-muted">
                      {c.result === 'pending' ? `Waiting for ${c.requirement === 'PM' ? 'the project owner' : c.requirement === 'TEC' ? 'the technical authority' : 'the financial authority'}` : `${c.verified_by ?? ''} · ${fmtDateTime(c.verified_at)}`}
                      {c.notes ? ` · ${c.notes}` : ''}
                    </span>
                  </span>
                  <Badge tone={c.result === 'ok' ? 'ok' : c.result === 'deviation' ? 'danger' : 'warn'}>{c.result === 'ok' ? 'Verified' : c.result === 'deviation' ? 'Deviation' : 'Pending'}</Badge>
                  {c.can_verify && c.result !== 'ok' ? (
                    <Action
                      label="Verify" operation="project.verify_agreement" base={{ check_id: c.id }} size="sm" variant="primary"
                      title={CHECK_NAMES[c.check] ?? 'Verify agreement'}
                      fields={[
                        { name: 'result', label: 'Result', type: 'select', required: true, options: [{ value: 'ok', label: 'Matches the approved offer or instruction' }, { value: 'deviation', label: 'Deviation found' }] },
                        { name: 'notes', label: 'Notes', type: 'textarea', help: 'Required for a deviation.' },
                      ]}
                    />
                  ) : null}
                </Row>
              ))}
            </ul>
          </Section>
        ) : null;
  const decisionsFirst = data.approvals.some((x) => x.state === 'open'), agreementFirst = checks.length > 0;

  // the step says what comes next; everything else that may be done stands in its own card after it
  const ways = divide(<>
    {can.assign_work ? <Button asChild variant="secondary"><Link href={`/tasks/new?project=${p.id}`}><ClipboardList className="size-4" aria-hidden="true" />Assign work</Link></Button> : null}
    {can.submit_log ? <Button asChild variant="secondary"><Link href={`/reports/log?project=${p.id}`}><CalendarPlus className="size-4" aria-hidden="true" />Daily log</Link></Button> : null}
    {can.edit_draft ? <Button asChild variant="secondary"><Link href={`/projects/new?draft=${p.id}`}>Edit intake</Link></Button> : null}
    {can.submit ? <Action label="Submit intake" operation="project.submit" base={base} variant={main} /> : null}
    {can.resolve_duplicate ? (
      <Action
        label="Resolve duplicate" operation="project.resolve_duplicate" base={base} variant={main}
        fields={[
          { name: 'resolution', label: 'Decision', type: 'select', required: true, options: [{ value: 'separate', label: 'Separate scope: keep both' }, { value: 'link', label: 'Related: link the two projects' }, { value: 'consolidate', label: 'Same account: close this intake in favour of the other' }] },
          { name: 'related_project_id', label: 'Other project', type: 'select', options: (data.duplicates ?? []).map((d) => ({ value: d.id, label: `${d.ref} ${d.name}` })) },
          { name: 'reason', label: 'Reason', type: 'textarea', required: true },
        ]}
      />
    ) : null}
    {can.request_pursuit ? (
      <Action
        label="Request pursuit decision" operation="project.request_pursuit" base={base} variant={main}
        description="Management decides whether Luxurycon pursues this opportunity, and names the project owner."
        fields={[
          { name: 'pm_id', label: 'Proposed project owner', type: 'person', required: true },
          { name: 'bid_deadline', label: 'Offer deadline', type: 'datetime', required: true },
          { name: 'effort_limit', label: 'Effort limit', required: true, help: 'For example: 40 working hours.' },
          { name: 'deliverables', label: 'What the pursuit will produce', type: 'textarea', required: true },
          { name: 'funding_needed', label: 'The pursuit needs money', type: 'checkbox', help: 'Adds a financial decision.' },
          { name: 'pursuit_allowance', label: 'Requested allowance', type: 'number', showIf: { field: 'funding_needed', equals: true } },
          { name: 'currency', label: 'Currency', defaultValue: 'ETB', showIf: { field: 'funding_needed', equals: true } },
        ]}
      />
    ) : null}
    {can.request_internal_start ? (
      <Action
        label="Request charter approval" operation="project.request_internal_start" base={base} variant={main}
        description="File the charter in this project under C15 first. Management approves the sponsor, outcome and resources."
        fields={[
          { name: 'pm_id', label: 'Proposed project owner', type: 'person', required: true },
          { name: 'outcome', label: 'Outcome and completion test', type: 'textarea', required: true },
          { name: 'resources', label: 'People and resources', type: 'textarea', required: true },
          { name: 'milestone_due', label: 'First milestone date', type: 'date', required: true },
          { name: 'funding_needed', label: 'The initiative needs a budget', type: 'checkbox', help: 'Adds a financial decision.' },
          { name: 'budget_amount', label: 'Requested amount', type: 'number', showIf: { field: 'funding_needed', equals: true } },
          { name: 'currency', label: 'Currency', defaultValue: 'ETB', showIf: { field: 'funding_needed', equals: true } },
        ]}
      />
    ) : null}
    {can.request_offer_approval ? (
      <Action
        label="Send offer for approval" operation="project.request_offer_approval" base={base} variant={main}
        description="The technical authority decides the technical part and the financial authority the commercial part, on these exact revisions."
        fields={[
          { name: 'revision_ids', label: 'Records that make up the offer', type: 'multiselect', required: true, options: revisionOptions, help: revisionOptions.length ? undefined : 'File the offer records in this project first.' },
          { name: 'note', label: 'Note for the approvers', type: 'textarea' },
        ]}
      />
    ) : null}
    {can.record_submission ? (
      <Action
        label="Record offer as submitted" operation="project.record_submission" base={base}
        description="Use after both offer decisions are approved and the dispatch record is filed."
        fields={[{ name: 'note', label: 'How and when it was sent', type: 'textarea', required: true }]}
      />
    ) : null}
    {can.record_award ? (
      <Action label="Record award" operation="project.record_award" base={base} variant={main} description="An award does not start execution. A signed agreement must still be verified." fields={[{ name: 'award_evidence', label: 'Award evidence', type: 'textarea', required: true, help: 'Letter reference, date and who received it.' }]} />
    ) : null}
    {can.revise_bid ? (
      <Action label="Reopen the offer for revision" operation="project.revise_bid" base={base} fields={[{ name: 'reason', label: 'Reason', type: 'textarea', required: true }]} />
    ) : null}
    {can.attach_agreement && !data.agreement ? (
      <Action
        label="Attach signed agreement" operation="project.attach_agreement" base={base} variant={p.stage === 'awarded' || p.entry_route === 'direct' ? main : 'secondary'}
        description="The signed copy is filed under A03 in this project and then verified by the project owner, the technical authority and the financial authority."
        fields={[
          { name: 'file', label: 'Signed agreement (scan or PDF)', type: 'files', required: true, register: { target: 'document_id', fixedClass: 'FILE.A03', project_id: p.id, titlePrefix: 'Signed agreement: ', single: true } },
          { name: 'agreement_ref', label: 'Agreement reference', required: true, defaultValue: p.external_contract_ref ?? '' },
          { name: 'counterparty', label: 'Counterparty', required: true, defaultValue: p.client_name ?? '' },
          { name: 'agreement_date', label: 'Date signed', type: 'date' },
          { name: 'effective_date', label: 'Effective date', type: 'date' },
          { name: 'contract_value', label: 'Contract value', type: 'number', help: 'Visible to management and finance only.' },
          { name: 'currency', label: 'Currency', defaultValue: 'ETB' },
        ]}
      />
    ) : null}
    {can.request_activation ? (
      <Action
        label="Request activation" operation="project.request_activation" base={base} variant={p.stage === 'awarded' || p.entry_route === 'direct' ? main : 'secondary'}
        description="Management activates the job once the signed agreement is verified. The project keeps the same reference."
        fields={[{ name: 'pm_id', label: 'Project owner', type: 'person', required: true, defaultValue: p.pm_id ?? '' }]}
      />
    ) : null}
    {can.start ? <Action label="Start execution" operation="project.start" base={base} variant={main} confirm="Start execution? Package weights must total 100%, one package must be released and the baseline records must be filed." /> : null}
    {can.begin_testing ? <Action label="Begin testing" operation="project.begin_testing" base={base} variant={main} description={testGap ? `Still missing: ${gaps.flatMap((g) => g.items.map((x) => x.label)).join(', ')}. ${data.evidence_enforcement === 'enforce' ? 'Testing cannot begin without them.' : 'This is a warning. Management has not switched on blocking.'}` : undefined} fields={[{ name: 'test_scope', label: 'What will be tested', type: 'textarea', required: true }]} /> : null}
    {can.request_handover ? (
      <Action
        label="Request handover decision" operation="project.request_handover" base={base} variant={main}
        description="The technical authority decides acceptance for handover."
        fields={[
          { name: 'client_evidence', label: 'Client acceptance evidence', type: 'textarea', required: true },
          { name: 'open_items', label: 'Open items and who owns them', type: 'textarea', required: true, help: 'Write "None" if there are none.' },
        ]}
      />
    ) : null}
    {can.rework ? <Action label="Return to execution" operation="project.rework" base={base} fields={[{ name: 'reason', label: 'What failed in testing', type: 'textarea', required: true }]} /> : null}
    {can.request_close ? (
      <Action
        label="Request closure" operation="project.request_close" base={base} variant={main}
        description="Closure needs independent technical and financial clearance, and no open work."
        fields={[
          { name: 'handover_ref', label: 'Handover record', required: true },
          { name: 'finance_reconciliation', label: 'Financial reconciliation', type: 'textarea', required: true },
          { name: 'unresolved_obligations', label: 'Remaining obligations', type: 'textarea', required: true, help: 'Warranty, retention, defects. Write "None" if there are none.' },
          { name: 'residual_owner_id', label: 'Who holds the remaining obligations', type: 'person' },
        ]}
      />
    ) : null}
    {can.set_owner ? (
      <Action label={p.pm_id ? 'Change project owner' : 'Name project owner'} operation="project.set_owner" base={base} fields={[
        { name: 'pm_id', label: 'Project owner', type: 'person', required: true },
        { name: 'reason', label: 'Reason', type: 'textarea', required: true },
      ]} />
    ) : null}
    {can.request_pause ? (
      <Action
        label={p.is_paused ? 'Request resume' : 'Request pause'} operation="project.request_pause" base={{ ...base, resume: p.is_paused }}
        description={p.is_paused ? 'Management decides whether work resumes.' : 'Management decides the pause. While paused, no work is assigned or started in this project.'}
        fields={[{ name: 'reason', label: 'Reason', type: 'textarea', required: true }]}
      />
    ) : null}
    {can.request_stop ? (
      <Action
        label="Close as unsuccessful" operation="project.request_stop" base={base}
        description="Management decides. The record and its history are kept."
        fields={[
          { name: 'outcome', label: 'Outcome', type: 'select', required: true, options: STOP_OUTCOMES },
          { name: 'reason', label: 'Reason', type: 'textarea', required: true },
          { name: 'pursuit_cost', label: 'Total pursuit cost', type: 'number' },
          { name: 'zero_spend_confirmed', label: 'Nothing was spent on this pursuit', type: 'checkbox' },
        ]}
      />
    ) : null}
    {can.request_terminate ? (
      <Action
        label="Request termination" operation="project.request_terminate" base={base} variant="danger"
        description="Ends an activated job before completion. Management decides. Notices, custody and payment records stay open under the named owner."
        fields={[
          { name: 'basis', label: 'Basis for termination', type: 'textarea', required: true },
          { name: 'settlement_owner_id', label: 'Who settles the remaining obligations', type: 'person', required: true },
        ]}
      />
    ) : null}
  </>);

  return (
    <>
      <Hero
        under={Boolean(step)}
        back={{ href: '/projects', label: 'Projects' }}
        kicker={p.ref ?? 'Draft, not yet registered'}
        title={p.name}
        meta={<>{p.client_name ? <span>{p.client_name}</span> : p.entry_route === 'internal' ? <span>Internal initiative</span> : null}{p.site_location ? <span className="hidden sm:inline">{p.site_location}</span> : null}{p.owner_name ? <span>Owner: {p.owner_name}</span> : null}</>}
        state={
          <>
            <StateBadge kind="project" state={p.stage} />
            {p.is_paused ? <Badge tone="danger">Paused</Badge> : null}
            {data.task_summary.overdue ? <Badge tone="danger">{data.task_summary.overdue} overdue</Badge> : null}
            {data.task_summary.blocked ? <Badge tone="warn">{data.task_summary.blocked} on hold</Badge> : null}
          </>
        }
        figure={started ? (
          <HeroProgress
            label={`Accepted progress today, ${fmtDate(today)}`} accepted={data.progress.status === 'ok' ? Number(data.progress.accepted_pct) : null}
            planned={data.progress.status === 'ok' ? data.progress.planned_pct : null} reason={data.progress.reason}
          />
        ) : p.bid_deadline && ['intake', 'pursuit'].includes(p.stage) ? (
          <div className="lg:text-right">
            <p className="text-sm text-muted">Offer deadline</p>
            <p className="num mt-1 text-2xl font-semibold tracking-tight sm:text-3xl">{fmtDateTime(p.bid_deadline)}</p>
            {new Date(p.bid_deadline).getTime() < now ? <p className="mt-1 text-sm font-semibold text-danger">The deadline has passed</p> : null}
          </div>
        ) : null}
      >
        <Journey legs={journey(p.entry_route, p.stage, data.history)} />
      </Hero>

      <StepCard text={step} holder={data.next.holder_names} idle={p.stage === 'closed'} mine={mine || Boolean(decide) || checks.length > 0} ring={Boolean(decide) || checks.length > 0}>
        {others.length ? <p className="w-full text-sm">Waiting for a decision: {others.map((a, i) => <span key={a.id}>{i ? ', ' : ''}<Link href={decideAt(a.id)} className="font-semibold underline underline-offset-4">{a.title}</Link></span>)}.</p> : null}
        {missing ? <p className="w-full text-sm">{gaps.map((g) => `${filedOf(data.readiness[g.gate])}. ${g.items.length === 1 ? 'The required one is' : 'The required ones are'} needed to ${lower(GATE_NAMES[g.gate] ?? g.gate)}`).join('. ')}. <a href="#blocks" className="font-semibold underline underline-offset-4">See which</a></p> : null}
        {decide ? <Button asChild><Link href={decideAt(decide.id)}>Open the decision</Link></Button> : checks.length ? <Button asChild><a href="#agreement">Go to the checks</a></Button> : toPackages ? <Button asChild><a href="#packages">Go to the work packages</a></Button> : toRecords ? <Button asChild><Link href={addRecord(gaps[0]?.items.length === 1 ? gaps[0].items[0].class_code : undefined)}>Add record</Link></Button> : null}
        {ways.main}
      </StepCard>
      <OtherActions>{ways.more}</OtherActions>

      {!['draft', 'intake'].includes(p.stage) ? <>
        <AreaTiles label="Parts of this project" items={[
          { href: `/projects/${p.id}/engineering`, title: 'Technical and quality', text: 'Programme, submittals, inspections and defects', icon: Hammer },
          { href: `/projects/${p.id}/stock`, title: 'Stock', text: 'Material and equipment of this project', icon: Box },
          { href: `/projects/${p.id}/purchasing`, title: 'Purchasing', text: 'What was requested, ordered and delivered', icon: ShoppingCart },
          { href: `/projects/${p.id}/contracts`, title: 'Contracts', text: 'Agreements, changes and permits', icon: PenLine },
        ]} />
      </> : null}

      <nav aria-label="On this page" className="-mx-3 mb-4 flex gap-x-5 overflow-x-auto px-3 text-sm sm:mx-0 sm:flex-wrap sm:overflow-visible sm:px-0 print:hidden">
        {parts.map(([to, label]) => <a key={to} href={`#${to}`} className="tap relative inline-flex min-h-11 items-center font-medium whitespace-nowrap text-brand underline-offset-4 hover:underline">{label}</a>)}
      </nav>

      <Split side={<>
        <Section id="details" title="Project" className="scroll-mt-20">
          <Facts className="border-b border-rule" items={[
            ['Started as', ENTRY_ROUTES[p.entry_route] ?? p.entry_route],
            ['Client', p.client_name],
            ['Sponsor', p.sponsor_name],
            ['Location', p.site_location],
            ['Owner', p.owner_name ?? (['draft', 'intake'].includes(p.stage) ? 'Named when management decides' : <span className="font-semibold text-danger">No owner</span>)],
            ['Proposed by', p.creator_name],
            ['Lead division', p.lead_division],
            ['Also involved', p.contributing_divisions?.length ? p.contributing_divisions.join(', ') : null],
            ['Technical authority', holderLine(data.authority.tec)],
            ['Financial authority', holderLine(data.authority.fin)],
            ['Offer deadline', p.bid_deadline ? fmtDateTime(p.bid_deadline) : null],
            ['Effort limit', p.effort_limit],
            ['Offers submitted', p.submission_no ? String(p.submission_no) : null],
            ['Agreement ref', p.external_contract_ref],
            ['Registered', fmtDateTime(p.intake_at)],
            ['Activated', fmtDateTime(p.activated_at)],
            ['Closed', fmtDateTime(p.closed_at)],
            ['Outcome', p.outcome ? `${p.outcome}${p.outcome_reason ? `: ${p.outcome_reason}` : ''}` : null],
            ['Remaining obligations with', p.residual_owner_name],
            ['Related project', p.related_project ? <Link key="r" className="font-medium underline underline-offset-4" href={`/projects/${p.related_project.id}`}>{p.related_project.ref} {p.related_project.name}</Link> : null],
            ['Duplicate review', p.duplicate_resolution],
          ]} />
          {p.purpose ? <Row><p className="text-muted">Objective</p><p className="whitespace-pre-wrap">{p.purpose}</p></Row> : null}
          {p.intended_result ? <Row><p className="text-muted">Scope and intended result</p><p className="whitespace-pre-wrap">{p.intended_result}</p></Row> : null}
          {p.deliverables ? <Row><p className="text-muted">Deliverables</p><p className="whitespace-pre-wrap">{p.deliverables}</p></Row> : null}
          {data.team.length ? (
            <Row>
              <p className="text-muted">Project roles</p>
              <p>{data.team.map((t) => `${t.name} (${t.role})`).join(' · ')}</p>
            </Row>
          ) : null}
        </Section>

        {data.commercial_visible && data.commercial ? (
          <Section
            title="Commercial"
            action={can.update_commercials ? (
              <Action
                label="Update" operation="project.update_commercials" base={{ project_id: p.id }} size="sm" title="Update commercial figures"
                fields={[
                  { name: 'currency', label: 'Currency', defaultValue: data.commercial.currency ?? 'ETB' },
                  { name: 'preliminary_value', label: 'Estimated value', type: 'number', defaultValue: data.commercial.preliminary_value != null ? String(data.commercial.preliminary_value) : '' },
                  { name: 'pursuit_spend', label: 'Pursuit cost to date', type: 'number', defaultValue: data.commercial.pursuit_spend != null ? String(data.commercial.pursuit_spend) : '' },
                  { name: 'contract_value', label: 'Contract value', type: 'number', defaultValue: data.commercial.contract_value != null ? String(data.commercial.contract_value) : '' },
                  { name: 'reason', label: 'Reason for the change', type: 'textarea', required: true },
                ]}
              />
            ) : undefined}
          >
            <Facts items={[
              ['Estimated value', data.commercial.preliminary_value != null ? fmtMoney(data.commercial.preliminary_value, data.commercial.currency) : 'Not estimated'],
              ['Likely expenses', data.commercial.likely_expenses != null ? fmtMoney(data.commercial.likely_expenses, data.commercial.currency) : null],
              ['Pursuit allowance', data.commercial.pursuit_allowance != null ? fmtMoney(data.commercial.pursuit_allowance, data.commercial.currency) : null],
              ['Pursuit cost', data.commercial.pursuit_spend != null ? fmtMoney(data.commercial.pursuit_spend, data.commercial.currency) : 'Not recorded'],
              ['Contract value', data.commercial.contract_value != null ? fmtMoney(data.commercial.contract_value, data.commercial.currency) : null],
            ]} />
            <p className="px-4 py-2 text-sm text-muted">Visible to management, the financial authority and the accountant. An estimate is not signed work or revenue.</p>
          </Section>
        ) : null}

        <Section id="history" className="scroll-mt-20" title="History" count={data.history.length}>
          <History events={data.history} />
        </Section>
      </>}>
        {blocks.length ? (
          <Section id="blocks" title={blockTitle} count={blocks.length} className="scroll-mt-20">
            <ul>{blocks.slice(0, SHOWN).map((x) => <BlockRow key={x.key} x={x} />)}</ul>
            {blocks.length > SHOWN ? (
              <Expandable summary={<span className="font-semibold">{blocks.length - SHOWN} more</span>}><ul className="-mx-4 -mt-1 -mb-4 border-t border-rule sm:-mx-5 [&>:last-child]:border-b-0">{blocks.slice(SHOWN).map((x) => <BlockRow key={x.key} x={x} />)}</ul></Expandable>
            ) : null}
            {missing && !enforced ? <p className="px-4 py-3 text-sm text-muted sm:px-5">Missing records are shown as warnings. Management has not switched on blocking.</p> : null}
          </Section>
        ) : null}
        {decisionsFirst ? decisions : null}
        {agreementFirst ? agreement : null}
        {started ? (
          <Section id="progress" title="Progress" className="scroll-mt-20" action={<span className="num text-sm text-muted">{data.progress.baseline_revision ? `Baseline revision ${data.progress.baseline_revision}` : 'Baseline not yet approved'}</span>}>
            <div className="px-4 py-3 text-sm sm:px-5">
              {data.progress.status !== 'ok' ? <p className="font-semibold text-warn">{data.progress.reason}</p> : <p className="text-muted">Only quantities accepted by a reviewer count. Reported quantities and effort do not.</p>}
              <p className="num text-muted">Package weights total {fmtNumber(weightTotal, 2)}%.</p>
            </div>
            {trend && trend.length > 1 ? <div className="border-t border-rule"><p className="px-4 pt-3 text-sm text-muted sm:px-5">In the daily reports. Accepted and planned are the figures of each report day.</p><ProgressTrend points={trend} /></div> : null}
          </Section>
        ) : null}

        {needed.map(([gate, items]) => {
          const filed = items.filter((i) => i.satisfied).length;
          return (
            <Section key={gate} id={`needed-${gate}`} title={`Needed to: ${GATE_NAMES[gate] ?? gate}`} className="scroll-mt-20">
              <Expandable
                startOpen={items.length <= 4}
                summary={
                  <span className="block">
                    <span className="num block text-sm"><span className="font-semibold">{filedOf(items)}</span></span>
                    <Meter className="mt-2" value={(filed / items.length) * 100} done={filed === items.length} />
                  </span>
                }
              >
                <ul className="-mx-4 border-t border-rule sm:-mx-5">
                  {items.map((i) => (
                    <Row as="li" key={`${i.rule}-${i.class_code}-${i.kind}`} className="flex items-start gap-3">
                      {i.satisfied ? <Check className="mt-0.5 size-4 shrink-0 text-ok" aria-hidden="true" /> : <Minus className="mt-0.5 size-4 shrink-0 text-warn" aria-hidden="true" />}
                      <span className="min-w-0 flex-1">
                        <span className="font-semibold">{i.label}</span> <span className="num text-muted">{i.class_code.replace('FILE.', '')}</span>
                        {i.note ? <span className="block text-muted">{i.note}</span> : null}
                      </span>
                      <span className={i.satisfied ? 'text-ok' : i.kind === 'required' ? 'font-semibold text-warn' : 'text-muted'}>
                        {i.satisfied ? (i.satisfied_by === 'system' ? 'Recorded by the platform' : 'Filed') : i.kind === 'required' ? 'Missing' : 'If applicable'}
                      </span>
                    </Row>
                  ))}
                </ul>
                {p.stage !== 'draft' ? <Button asChild size="sm" variant="secondary" className="mt-3 print:hidden"><Link href={addRecord()}>Add record</Link></Button> : null}
              </Expandable>
            </Section>
          );
        })}

        {agreementFirst ? null : agreement}

        {started ? (
          <Section
            id="packages" title="Work packages" count={data.packages.length} className="scroll-mt-20"
            action={
              <span className="flex gap-2">
                {can.manage_packages ? <Action label="Add package" operation="package.save" base={{ project_id: p.id }} size="sm" fields={packageFields()} /> : null}
                {can.request_baseline_change ? <Button asChild size="sm" variant="secondary"><Link href={`/projects/${p.id}/baseline`}>Change baseline</Link></Button> : null}
              </span>
            }
          >
            {data.packages.length === 0 ? <Empty>No work packages yet. The project owner defines them before execution starts.</Empty> : data.packages.map((w) => {
              const late = w.state !== 'complete' && w.state !== 'cancelled' && Boolean(w.planned_finish) && (w.planned_finish as string) < today;
              const work = openTasks.filter((t) => t.work_package_id === w.id);
              return (
                <Expandable
                  key={w.id} emphasis={w.owner_id === me.person.id}
                  aside={can.release_package && w.state === 'planned' ? <span className="hidden sm:block">{release(w)}</span> : undefined}
                  summary={
                    <span className="grid gap-x-6 gap-y-2 md:grid-cols-[minmax(0,1fr)_14rem]">
                      <span className="min-w-0">
                        <span className="block font-semibold"><span className="num font-normal text-muted">{w.code}</span> {w.name}</span>
                        <span className="mt-1.5 flex flex-wrap items-center gap-x-3 gap-y-1.5 text-sm text-muted">{packageState(w)}{late ? <Badge tone="danger">Past its planned finish</Badge> : null}<span>{w.owner_name ?? <span className="font-semibold text-warn">No owner</span>}</span>{w.open_tasks ? <span className="num">{w.open_tasks} open task{w.open_tasks === 1 ? '' : 's'}</span> : null}</span>
                      </span>
                      <span className="block self-center text-sm">
                        <Meter className="h-2" value={Number(w.fraction ?? 0) * 100} done={w.state === 'complete'} />
                        <span className="num mt-1.5 flex flex-wrap justify-between gap-x-3"><span>{acceptedText(w)} <span className="text-muted">accepted</span></span><span className="text-muted">weight {fmtNumber(w.weight, 2)}%</span></span>
                      </span>
                    </span>
                  }
                >
                  <Facts className="px-0! py-0!" items={[
                    ['Planned', w.planned_start || w.planned_finish ? <span key="d" className="num">{w.planned_start ? fmtDate(w.planned_start) : 'Not set'} to {w.planned_finish ? fmtDate(w.planned_finish) : 'not set'}</span> : 'No planned dates'],
                    ['Complete', w.fraction != null ? `${fmtNumber(Number(w.fraction) * 100, 1)}%` : 'Not set'],
                    ['Reviewer', w.reviewer_name ?? 'None named'], ['Location', w.location],
                    ['Deliverable', w.deliverable ? <span key="v" className="whitespace-pre-wrap">{w.deliverable}</span> : null],
                    ['Acceptance checklist', w.acceptance_checklist ? <span key="a" className="whitespace-pre-wrap">{w.acceptance_checklist}</span> : null],
                  ]} />
                  {work.length ? (
                    <ul aria-label={`Open work in ${w.code}`} className="mt-2 border-t border-rule">
                      {work.map((t) => <li key={t.id} className="border-b border-rule"><Link href={`/tasks/${t.id}`} className="tap flex min-h-11 flex-wrap items-center justify-between gap-x-3 gap-y-1 py-2 text-sm hover:underline"><span><span className="num text-muted">{t.ref}</span> <span className="font-semibold">{t.title}</span></span><StateBadge kind="task" state={t.state} /></Link></li>)}
                    </ul>
                  ) : null}
                  <div className="mt-3 flex flex-wrap gap-2 empty:hidden print:hidden">
                    {can.manage_packages ? <Action label="Edit" operation="package.save" base={{ project_id: p.id, package_id: w.id }} size="sm" title={`Edit ${w.code}`} fields={packageFields(w)} /> : null}
                    {can.release_package && w.state === 'planned' ? <span className="sm:hidden">{release(w)}</span> : null}
                  </div>
                </Expandable>
              );
            })}
          </Section>
        ) : null}

        <Section id="work" title="Open work" count={openTasks.length} className="scroll-mt-20" action={<span className="num text-sm text-muted">{data.task_summary.overdue} overdue · {data.task_summary.blocked} blocked · {data.task_summary.in_review} in review · {data.task_summary.closed} closed</span>}>
          {openTasks.length === 0 ? <Empty>No open work in this project that you can see.</Empty> : fold(openTasks.map((t) => (
            <RowLink
              key={t.id} href={`/tasks/${t.id}`} refText={t.ref} title={t.title}
              meta={<><span>{t.owner_id ? names.get(t.owner_id) ?? 'Assigned' : 'No owner yet'}</span>{t.due_at ? <span className={`num ${new Date(t.due_at).getTime() < now ? 'font-semibold text-danger' : ''}`}>Due {fmtDateTime(t.due_at)}</span> : null}</>}
              right={<StateBadge kind="task" state={t.state} />}
            />
          )), 'open tasks')}
        </Section>

        {decisionsFirst ? null : decisions}

        <Section id="records" title="Records" count={records.length} className="scroll-mt-20" action={p.stage !== 'draft' ? <Button asChild size="sm" variant="secondary"><Link href={`/documents/new?project=${p.id}`}>Add record</Link></Button> : undefined}>
          {records.length === 0 ? <Empty>No records are filed in this project that you can see.</Empty> : fold(records.map((d) => (
            <div key={d.id} className="enter-row flex flex-wrap items-center border-b border-rule sm:flex-nowrap [&>a]:border-b-0">
              <div className="min-w-0 flex-1 basis-full sm:basis-0 [&>a]:border-b-0">
                <RowLink
                  href={`/documents/${d.id}`} refText={`${d.ref} · ${String(d.filing_class_code).replace('FILE.', '')}`} title={d.title}
                  meta={<span className="num">{fmtDate(d.created_at)}</span>}
                  right={d.current_revision_id ? null : <Badge tone="warn">Not yet approved</Badge>}
                />
              </div>
              {d.current_revision_id ? <EvidencePreview revisionId={d.current_revision_id} title={`${d.ref} ${d.title}`} label="Preview" className="-mt-2 px-4 pb-1 sm:mt-0 sm:px-5 sm:pb-0 print:hidden" /> : null}
            </div>
          )), 'records')}
        </Section>
      </Split>
    </>
  );
}
