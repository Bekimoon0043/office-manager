import Link from 'next/link';
import { notFound } from 'next/navigation';
import { getMe } from '@/lib/session';
import { read } from '@/lib/core/queries';
import { evidenceOptions, filingClassOptions } from '@/lib/data';
import { fmtDateTime, fmtRelative } from '@/lib/format';
import type { Approval, EvidenceDoc, HistoryEvent, NextStepInfo } from '@/lib/types';
import { createClient } from '@/lib/supabase/server';
import { ProjectLink } from '@/components/project-link';
import { Action, type FieldSpec, type Option } from '@/components/action';
import { GateList, History, SubmissionSummary } from '@/components/decision';
import { EvidenceChips } from '@/components/decisions/evidence-list';
import { TaskJourney } from '@/components/decisions/task-journey';
import { DecisionTrack } from '@/components/decisions/track';
import { Attention } from '@/components/decisions/attention';
import { Expandable } from '@/components/motion/expandable';
import { Button } from '@/components/ui/button';
import { Badge, Empty, Facts, NextStep, PageHeader, Row, Section, Split, StateBadge } from '@/components/ui/display';

export const metadata = { title: 'Task' };

type TaskDetail = {
  task: {
    id: string; ref: string; kind: 'personal' | 'controlled'; title: string; state: string; version: number;
    intended_result: string | null; description: string | null; acceptance_checklist: string | null; priority: string | null;
    owner_id: string | null; owner_name: string | null; creator_id: string; creator_name: string | null; assigner_name: string | null;
    reviewer_id: string | null; reviewer_name: string | null; final_authority: string | null; due_at: string | null;
    original_due_at: string | null; planned_start: string | null; overdue: boolean; evidence_required: boolean;
    clarification: string | null; dispute_reason: string | null; dispute_at: string | null; outcome_reason: string | null;
    residual_obligations: string | null; correction_due_at: string | null; request_reason: string | null; requested_date: string | null;
    project: { id: string; ref: string; name: string } | null; process: { id: string; code: string; name: string } | null;
    package: { id: string; code: string; name: string; unit: string | null; measurement: 'quantity' | 'milestone' } | null;
    division: string | null; linked_task: { id: string; ref: string; title: string } | null;
    project_id: string | null; process_id: string | null;
  };
  next: NextStepInfo;
  submissions: Array<{
    id: string; revision_no: number; summary: string; state: string; submitted_at: string; submitted_by_name: string | null;
    decided_by_name: string | null; decided_at: string | null; decision_reason: string | null; failed_criteria: string | null;
    quantity_claimed: number | null; quantity_accepted: number | null; fraction_claimed: number | null; fraction_accepted: number | null;
    evidence_docs: EvidenceDoc[];
  }>;
  blockers: Array<{
    id: string; reason_code: string; impact: string; explanation: string | null; external_party: string | null; state: string;
    follow_up_owner_name: string | null; next_check_at: string; last_update: string | null; last_update_at: string | null;
    raised_by_name: string | null; raised_at: string; resolved_by_name: string | null; resolved_at: string | null; resolution: string | null;
    can_resolve: boolean; can_update: boolean; can_check: boolean; checked_state: 'waiting' | 'confirmed' | 'refused'; checked_by_name: string | null; checked_note: string | null; checked_from: string | null; checked_to: string | null;
  }>;
  dependencies: Array<{ id: string; kind: string; required_event: string | null; note: string | null; satisfied: boolean; task: { id: string; ref: string; title: string; state: string; owner: string | null } }>;
  dependents: Array<{ id: string; ref: string; title: string; state: string; kind: string }>;
  deadline_requests: Array<{
    id: string; prior_due_at: string | null; requested_due_at: string; reason: string; impact: string; recovery_plan: string | null; state: string;
    requested_by_name: string | null; requested_at: string; decided_by_name: string | null; decision_reason: string | null; can_decide: boolean;
  }>;
  review: Approval | null;
  history: HistoryEvent[];
  can: Record<string, boolean>;
  move_to: Array<{ value: string; label: string }> | null;
};

const HOLD_REASONS = [
  { value: 'information', label: 'Missing information' }, { value: 'decision', label: 'Waiting for a decision' },
  { value: 'material', label: 'Material or equipment' }, { value: 'access', label: 'Site or system access' },
  { value: 'predecessor', label: 'Earlier work not finished' }, { value: 'external', label: 'External party' },
  { value: 'resource', label: 'People or capacity' }, { value: 'other', label: 'Other' },
];

export default async function TaskPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const me = await getMe();
  const data = await read<TaskDetail | null>('get_task', { p_id: id });
  if (!data) notFound();
  const { task: t } = data;
  // work that belongs to a renewal is submitted, corrected and ended on the renewal case
  const { data: renewal } = await (await createClient()).from('renewal_cases').select('id, ref').eq('task_id', t.id).maybeSingle();
  const can: Record<string, boolean> = renewal ? { ...data.can, submit: false, revise: false, cancel: false, reopen: false, invalidate: false } : data.can;
  const defect = t.project_id ? await read<{ id: string; ref: string; title: string } | null>('defect_for_task', { p_task: t.id }) : null;
  const base = { task_id: t.id, expected_version: t.version };
  const mine = t.owner_id === me.person.id && ['assigned', 'ready', 'active', 'correction'].includes(t.state);
  const canDecide = data.review?.gates.some((g) => g.can_decide) && data.review?.request.state === 'open';
  // the stored sentence describes the step to everybody; the person whose move it is reads it as a command
  const waitsFor = data.next.text?.startsWith('Waits for:');
  const command = canDecide ? 'Decide on the submitted work.'
    : !mine || waitsFor ? null
      : renewal && ['active', 'correction'].includes(t.state) ? 'Continue in the renewal case.'
        : can.acknowledge ? 'Acknowledge this task.'
          : can.start ? 'Start the work.'
            : can.personal_done ? 'Do the work and mark it done.'
              : can.submit ? 'Complete the work and submit it with evidence.'
                : can.revise ? 'Correct the returned work and submit it again.' : null;

  const [evidence, classes] = can.submit
    ? await Promise.all([evidenceOptions({ projectId: t.project_id, processId: t.process_id }), filingClassOptions(t.project_id ? 'project' : 'company')])
    : [[], []];

  const canLink = t.kind === 'controlled' && !['closed', 'declined', 'cancelled'].includes(t.state) && (can.remove_dependency || t.owner_id === me.person.id || t.creator_id === me.person.id);
  let dependencyOptions: Option[] = [];
  if (canLink) {
    const supabase = await createClient();
    const linked = new Set(data.dependencies.map((d) => d.task.id));
    const { data: others } = await supabase.from('tasks').select('id, ref, title').eq('kind', 'controlled').neq('id', t.id)
      .in('state', ['requested', 'assigned', 'ready', 'active', 'blocked', 'review', 'correction']).order('updated_at', { ascending: false }).limit(200);
    dependencyOptions = (others ?? []).filter((o) => !linked.has(o.id as string)).map((o) => ({ value: o.id as string, label: `${o.ref} ${o.title}` }));
  }

  const assignFields: FieldSpec[] = [
    { name: 'owner_id', label: 'Accountable owner', type: 'person', required: true },
    { name: 'due_at', label: 'Due', type: 'datetime', required: true },
    { name: 'acceptance_checklist', label: 'Acceptance checklist', type: 'textarea', required: !t.acceptance_checklist, defaultValue: t.acceptance_checklist ?? '', help: 'How the reviewer will tell that the work is complete.' },
    { name: 'reviewer_id', label: 'Reviewer', type: 'person', help: 'Someone other than the owner. Left empty, the review goes to management.' },
    { name: 'final_authority', label: 'Final decision after review', type: 'select', options: [{ value: 'TEC', label: 'Technical authority' }, { value: 'FIN', label: 'Financial authority' }, { value: 'TEC_FIN', label: 'Technical and financial authority' }], help: 'Only when the result needs a technical or financial decision.' },
    { name: 'planned_start', label: 'Planned start', type: 'datetime' },
  ];

  const submitFields: FieldSpec[] = [
    { name: 'summary', label: 'What was completed', type: 'textarea', required: true },
    ...(t.package?.measurement === 'quantity'
      ? [{ name: 'quantity_claimed', label: `Quantity completed in this submission${t.package.unit ? ` (${t.package.unit})` : ''}`, type: 'number' as const, help: 'Counts as progress only after the reviewer accepts it.' }]
      : t.package?.measurement === 'milestone'
        ? [{ name: 'fraction_claimed', label: 'Milestone completion reached (%)', type: 'number' as const, scale: 0.01 }]
        : []),
    { name: 'evidence', label: 'Evidence already registered', type: 'evidence', options: evidence, help: t.evidence_required ? 'At least one evidence record is required.' : undefined },
    { name: 'new_files', label: 'Add new evidence (photos, files)', type: 'files', register: { target: 'evidence', classField: 'evidence_class', project_id: t.project_id, process_id: t.process_id, titlePrefix: `${t.ref} ` } },
    { name: 'evidence_class', label: 'File the new evidence under', type: 'select', options: classes, local: true, help: 'Needed only when you add new files.' },
    { name: 'unresolved_exceptions', label: 'Known gaps or open points', type: 'textarea' },
  ];

  const more = ['edit_draft', 'clarify', 'decline', 'block', 'dispute', 'request_deadline', 'set_due', 'set_reviewer', 'transfer', 'invalidate', 'reopen', 'withdraw', 'cancel'].some((k) => can[k]) || Boolean(data.move_to?.length);
  const texts = ([['Intended result', t.intended_result], ['Description', t.description], ['Reason for the request', t.request_reason], ['Acceptance checklist', t.acceptance_checklist]] as Array<[string, string | null]>).filter(([, x]) => x);

  const yours = mine || Boolean(canDecide);
  const openHolds = data.blockers.filter((b) => b.state === 'open').length;
  // an open hold stands before the deliveries, settled ones after them
  const holds = (
    <Section title="Holds" count={openHolds}>
      {data.blockers.map((b) => (
        <Row key={b.id} emphasis={b.state === 'open' && (b.can_resolve || b.can_check)}>
          <div className="flex flex-wrap items-center gap-2">
            <Badge tone={b.state === 'open' ? 'danger' : 'ok'}>{b.state === 'open' ? 'Open' : 'Cleared'}</Badge>
            <span className="font-semibold">{HOLD_REASONS.find((r) => r.value === b.reason_code)?.label ?? b.reason_code}</span>
            <span className="num text-muted">reported {fmtDateTime(b.raised_at)} by {b.raised_by_name}</span>
          </div>
          <p className="mt-1">{b.impact}</p>
          {b.explanation ? <p className="text-muted whitespace-pre-wrap">{b.explanation}</p> : null}
          <p className="mt-1 text-muted">
            Follow-up: {b.follow_up_owner_name}{b.external_party ? ` · external: ${b.external_party}` : ''}
            {b.state === 'open' ? ` · next check ${fmtDateTime(b.next_check_at)}` : ''}
          </p>
          {b.last_update ? <p className="mt-1">Update {fmtDateTime(b.last_update_at)}: {b.last_update}</p> : null}
          {b.resolution ? <p className="mt-1">Cleared {fmtDateTime(b.resolved_at)} by {b.resolved_by_name}: {b.resolution}</p> : null}
          {b.checked_state !== 'waiting' ? <p className="mt-1">{b.checked_state === 'confirmed' ? `Confirmed by ${b.checked_by_name}: ${fmtDateTime(b.checked_from)} to ${fmtDateTime(b.checked_to)}` : `Not confirmed by ${b.checked_by_name}`}{b.checked_note ? `. ${b.checked_note}` : ''}</p> : null}
          {b.can_check ? (
            <div className="mt-2 flex flex-wrap gap-2">
              <Action label="Confirm this hold" operation="task.check_hold" base={{ blocker_id: b.id, outcome: 'confirm' }} description="Confirm only if this really stopped the work. The due time does not change." fields={[{ name: 'from', label: 'Stopped from', type: 'datetime', help: 'Leave empty to keep the recorded time.' }, { name: 'to', label: 'Stopped until', type: 'datetime' }, { name: 'note', label: 'Note', type: 'textarea', help: 'Needed when you change a time.' }]} />
              <Action label="Did not stop the work" operation="task.check_hold" base={{ blocker_id: b.id, outcome: 'refuse' }} fields={[{ name: 'note', label: 'Reason', type: 'textarea', required: true }]} />
            </div>
          ) : null}
          {b.can_update || b.can_resolve ? (
            <div className="mt-2 flex flex-wrap gap-2">
              {b.can_resolve ? <Action label="Clear the hold" variant="primary" operation="task.blocker_resolve" base={{ blocker_id: b.id }} fields={[{ name: 'resolution', label: 'What resolved it', type: 'textarea', required: true }]} /> : null}
              {b.can_update ? <Action label="Post an update" operation="task.blocker_update" base={{ blocker_id: b.id }} fields={[{ name: 'update', label: 'Update', type: 'textarea', required: true }, { name: 'next_check_at', label: 'Next check', type: 'datetime', required: true }]} /> : null}
            </div>
          ) : null}
        </Row>
      ))}
    </Section>
  );
  const step = (
    <NextStep text={command ?? data.next.text} holder={data.next.holder_names} mine={yours}>
      {renewal ? <Button asChild variant="primary"><Link href={`/renewals/cases/${renewal.id}`}>Open the renewal case {renewal.ref}</Link></Button> : null}
      {can.acknowledge ? <Action label="Acknowledge" variant="primary" operation="task.acknowledge" base={base} /> : null}
      {can.start ? <Action label="Start work" variant="primary" operation="task.start" base={base} /> : null}
      {can.submit ? <Action label="Submit for review" variant="primary" operation="task.submit" base={base} fields={submitFields} description="The reviewer decides on exactly this revision. You cannot review your own work." /> : null}
      {can.personal_done ? <Action label="Mark done" variant="primary" operation="task.personal_done" base={base} /> : null}
      {can.revise ? <Action label="Start the correction" variant="primary" operation="task.revise" base={base} /> : null}
      {can.resume ? <Action label="Resume work" variant="primary" operation="task.resume" base={base} /> : null}
      {can.request ? <Action label="Send request" variant="primary" operation="task.request" base={base} confirm="The receiving lead will accept it, ask for details or decline. A request does not set a deadline for another person." /> : null}
      {can.assign ? <Action label="Assign" variant={can.request ? 'secondary' : 'primary'} operation="task.assign" base={base} fields={assignFields} /> : null}
      {can.close ? <Action label="Close" variant="primary" operation="task.close" base={base} /> : null}
    </NextStep>
  );

  return (
    <>
        <PageHeader
          kicker={<>{t.ref} · {t.kind === 'personal' ? 'Personal reminder' : 'Task'}</>}
          title={t.title}
          back={{ href: '/tasks', label: 'Tasks' }}
          state={
            <>
              <StateBadge kind="task" state={t.state} />
              {t.overdue ? <Badge tone="danger">Overdue</Badge> : null}
              {t.priority && t.priority !== 'normal' ? <Badge tone="warn">Priority: {t.priority}</Badge> : null}
              {t.owner_name ? <span className="text-sm text-muted">{t.owner_name}</span> : null}
              {t.due_at ? <span className={`num text-sm ${t.overdue ? 'font-semibold text-danger' : 'text-muted'}`} title={fmtDateTime(t.due_at)}>Due {fmtRelative(t.due_at)}</span> : null}
            </>
          }
        />

      {t.kind === 'controlled' ? <TaskJourney state={t.state} history={data.history} /> : null}
      <Attention on={Boolean(canDecide) || (mine && t.overdue)}>{step}</Attention>

      <Split
        side={
          <>
            <Section title="Details">
        <Facts
          items={[
            ['Owner', t.owner_name ?? 'Not assigned'],
            ['Due', t.due_at ? `${fmtDateTime(t.due_at)} (${fmtRelative(t.due_at)})` : null],
            t.original_due_at && t.original_due_at !== t.due_at ? ['Original due', fmtDateTime(t.original_due_at)] : null,
            t.correction_due_at ? ['Correction due', fmtDateTime(t.correction_due_at)] : null,
            ['Reviewer', t.kind === 'controlled' ? (t.reviewer_name ?? 'Management (none named)') : null],
            ['Final decision', t.final_authority ? t.final_authority.replace('_', ' + ') : null],
            ['Project', t.project ? <ProjectLink key="p" project={t.project} /> : null],
            ['Corrects defect', defect ? <Link key="d" className="font-semibold text-brand underline-offset-4 hover:underline" href={`/quality/defects/${defect.id}`}>{defect.ref} {defect.title}</Link> : null],
            ['Process', t.process?.name],
            ['Work package', t.package ? `${t.package.code} ${t.package.name}` : null],
            ['Receiving team', t.division],
            ['Requested by', t.creator_name],
            ['Assigned by', t.assigner_name],
            ['Requested for', t.requested_date ? fmtDateTime(t.requested_date) : null],
            ['Linked task', t.linked_task ? <Link key="l" className="font-semibold text-brand underline-offset-4 hover:underline" href={`/tasks/${t.linked_task.id}`}>{t.linked_task.ref} {t.linked_task.title}</Link> : null],
            ['Outcome', t.outcome_reason],
            ['Remaining duties', t.residual_obligations],
          ]}
        />
            </Section>
      <Section>
        <Expandable summary={<span className="flex min-h-8 items-center gap-2 text-base font-semibold">History<span className="num rounded-full bg-sunken px-2 text-xs leading-5 text-muted">{data.history.length}</span></span>}>
          <div className="-mx-4 sm:-mx-5"><History events={data.history} /></div>
        </Expandable>
      </Section>
          </>
        }
      >
      {t.clarification && t.state === 'draft' ? (
        <Section title="Details requested by the receiving lead"><p className="px-4 py-3 text-sm whitespace-pre-wrap">{t.clarification}</p></Section>
      ) : null}
      {t.dispute_at ? (
        <Section title="Assignment disputed">
          <p className="px-4 py-3 text-sm whitespace-pre-wrap">{t.dispute_reason}</p>
          {can.confirm_assignment ? (
            <div className="flex flex-wrap gap-2 px-4 pb-3">
              <Action label="Confirm the assignment" operation="task.confirm_assignment" base={base} fields={[{ name: 'reason', label: 'Decision and reason', type: 'textarea', required: true }]} />
            </div>
          ) : null}
        </Section>
      ) : null}

      {data.review && (t.state === 'review' || canDecide) ? (
        <Section title={canDecide ? 'Your decision' : 'Review'}>
          {data.review.gates.length > 1 ? <div className="border-b border-rule px-4 py-4 sm:px-5"><DecisionTrack gates={data.review.gates} open={data.review.request.state === 'open'} /></div> : null}
          <SubmissionSummary approval={data.review} />
          <GateList approval={data.review} />
        </Section>
      ) : null}

      {texts.length || more ? (
        <Section title="The work">
          {texts.map(([label, x]) => <Row key={label}><p className="font-semibold">{label}</p><p className="mt-0.5 max-w-prose whitespace-pre-wrap">{x}</p></Row>)}
          {more ? (
            <div className="flex flex-wrap gap-2 px-4 py-3">
          {can.edit_draft ? <Button asChild variant="secondary"><Link href={`/tasks/new?draft=${t.id}`}>Edit draft</Link></Button> : null}
          {can.clarify ? <Action label="Ask for details" operation="task.clarify" base={base} fields={[{ name: 'missing_details', label: 'What is missing', type: 'textarea', required: true }]} /> : null}
          {can.decline ? <Action label="Decline request" variant="danger" operation="task.decline" base={base} fields={[{ name: 'reason', label: 'Reason', type: 'textarea', required: true }]} /> : null}
          {can.block ? (
            <Action label="Report a hold" operation="task.block" base={base} description="The original due time stays visible. Name who will clear the hold and when it is checked next."
              fields={[
                { name: 'reason_code', label: 'Cause', type: 'select', options: HOLD_REASONS, required: true },
                { name: 'impact', label: 'Effect on this work', type: 'textarea', required: true },
                { name: 'explanation', label: 'Explanation', type: 'textarea', required: true },
                { name: 'follow_up_owner_id', label: 'Who follows up', type: 'person', required: true, help: 'A Luxurycon employee, also when the cause is external.' },
                { name: 'external_party', label: 'External party', type: 'text' },
                { name: 'next_check_at', label: 'Next check', type: 'datetime', required: true },
              ]} />
          ) : null}
          {can.dispute ? <Action label="Dispute assignment" operation="task.dispute" base={base} fields={[{ name: 'reason', label: 'Why this assignment should change', type: 'textarea', required: true }]} /> : null}
          {can.request_deadline ? (
            <Action label="Ask for a new due time" operation="task.request_deadline" base={{ task_id: t.id }}
              fields={[
                { name: 'requested_due_at', label: 'Requested due time', type: 'datetime', required: true },
                { name: 'reason', label: 'Reason', type: 'textarea', required: true },
                { name: 'impact', label: 'Effect on other work', type: 'textarea', required: true },
                { name: 'recovery_plan', label: 'Recovery plan', type: 'textarea' },
              ]} />
          ) : null}
          {can.set_due ? <Action label="Change due time" operation="task.set_due" base={base} fields={[{ name: 'due_at', label: 'New due time', type: 'datetime', required: true }, { name: 'reason', label: 'Reason', type: 'textarea', required: true }]} /> : null}
          {can.set_reviewer ? <Action label="Change reviewer" operation="task.set_reviewer" base={base} fields={[{ name: 'reviewer_id', label: 'Reviewer', type: 'person', required: true, excludePersonIds: t.owner_id ? [t.owner_id] : [] }, { name: 'reason', label: 'Reason', type: 'textarea', required: true }]} /> : null}
          {can.transfer ? (
            <Action label="Transfer" operation="task.transfer" base={base}
              fields={[
                { name: 'owner_id', label: 'New owner', type: 'person', required: true, excludePersonIds: t.owner_id ? [t.owner_id] : [] },
                { name: 'reason', label: 'Reason', type: 'textarea', required: true },
                { name: 'handover', label: 'Handover notes', type: 'textarea', required: true, help: 'Status, files and open points the new owner needs.' },
              ]} />
          ) : null}
          {can.invalidate ? <Action label="Withdraw the approval" variant="danger" operation="task.invalidate" base={base} fields={[{ name: 'reason', label: 'Reason', type: 'textarea', required: true }, { name: 'correction_due', label: 'Correction due', type: 'datetime', required: true }]} /> : null}
          {can.reopen ? <Action label="Reopen" operation="task.reopen" base={base} fields={[{ name: 'failed_criterion', label: 'Criterion that failed', type: 'textarea', required: true }, { name: 'due_at', label: 'New due time', type: 'datetime', required: true }]} /> : null}
          {can.withdraw ? <Action label="Withdraw" variant="danger" operation="task.withdraw" base={base} fields={[{ name: 'reason', label: 'Reason', type: 'textarea', required: true }]} /> : null}
          {can.cancel ? (
            <Action label="Cancel task" variant="danger" operation="task.cancel" base={base}
              fields={[
                { name: 'reason', label: 'Reason', type: 'textarea', required: true },
                { name: 'impact', label: 'Effect on dependent work', type: 'textarea' },
                { name: 'residual_obligations', label: 'Duties that remain', type: 'textarea' },
              ]} />
          ) : null}
          {data.move_to?.length ? <Action label="Move to another process" operation="case.transfer" base={{ task_id: t.id }} description="The case keeps its number and history. Its new process owner is told." fields={[{ name: 'process_id', label: 'New process', type: 'select', required: true, options: data.move_to }, { name: 'reason', label: 'Reason', type: 'textarea', required: true }]} /> : null}
            </div>
          ) : null}
        </Section>
      ) : null}

      {openHolds ? holds : null}

      {t.kind === 'controlled' ? (
        <>
          <Section title="Submissions" count={data.submissions.length}>
            {data.submissions.length === 0 ? <Empty>Nothing has been submitted yet.</Empty> : data.submissions.map((s) => (
              <Row key={s.id}>
                <div className="flex flex-wrap items-center gap-2">
                  <span className="num font-semibold">R{String(s.revision_no).padStart(2, '0')}</span>
                  <Badge tone={s.state === 'accepted' ? 'ok' : s.state === 'submitted' ? 'warn' : s.state === 'returned' || s.state === 'refused' ? 'danger' : 'neutral'}>{s.state}</Badge>
                  <span className="num text-muted">{fmtDateTime(s.submitted_at)} · {s.submitted_by_name}</span>
                </div>
                <p className="mt-1 whitespace-pre-wrap">{s.summary}</p>
                {s.quantity_claimed !== null ? <p className="num mt-1">Reported {s.quantity_claimed}{s.quantity_accepted !== null ? ` · accepted ${s.quantity_accepted}` : ''}</p> : null}
                {s.fraction_claimed !== null ? <p className="num mt-1">Reported {Math.round(s.fraction_claimed * 1000) / 10}%{s.fraction_accepted !== null ? ` · accepted ${Math.round(s.fraction_accepted * 1000) / 10}%` : ''}</p> : null}
                {s.evidence_docs.length ? (
                  <div className="mt-2 space-y-1.5">
                    <EvidenceChips docs={s.evidence_docs} />
                    <p className="text-muted">Records: {s.evidence_docs.map((e, i) => <span key={e.revision_id}>{i ? ', ' : ''}<Link className="num font-semibold text-brand underline-offset-4 hover:underline" href={`/documents/${e.document_id}`}>{e.ref}</Link></span>)}</p>
                  </div>
                ) : null}
                {s.decided_by_name ? <p className="mt-1 text-muted">{s.decided_by_name} · {fmtDateTime(s.decided_at)}{s.failed_criteria ? `: ${s.failed_criteria}` : s.decision_reason ? `: ${s.decision_reason}` : ''}</p> : null}
              </Row>
            ))}
          </Section>

          {openHolds ? null : holds}

          <Section
            title="Dependencies" count={data.dependencies.length}
            action={dependencyOptions.length ? (
              <Action
                label="Add" operation="task.add_dependency" base={{ task_id: t.id }} size="sm" title="Add a dependency" description="Name the other task this work waits for. A circular link is refused."
                fields={[
                  { name: 'depends_on_task_id', label: 'Task', type: 'select', required: true, options: dependencyOptions },
                  { name: 'kind', label: 'Effect', type: 'select', required: true, defaultValue: 'hard_start', options: [{ value: 'hard_start', label: 'It must finish before this starts' }, { value: 'hard_finish', label: 'It must finish before this is submitted' }, { value: 'advisory', label: 'For information only' }] },
                  { name: 'note', label: 'What is needed from it', type: 'textarea' },
                ]}
              />
            ) : null}
          >
            {data.dependencies.map((d) => (
              <Row key={d.id} className="flex flex-wrap items-center gap-x-3 gap-y-1">
                <Badge tone={d.satisfied ? 'ok' : 'warn'}>{d.satisfied ? 'Met' : 'Waiting'}</Badge>
                <Link href={`/tasks/${d.task.id}`} className="font-semibold text-brand underline-offset-4 hover:underline"><span className="num">{d.task.ref}</span> {d.task.title}</Link>
                <span className="text-muted">{d.kind === 'hard_start' ? 'must finish before this starts' : d.kind === 'hard_finish' ? 'must finish before this is submitted' : 'for information'} · {d.task.owner ?? 'no owner'}</span>
                {can.remove_dependency ? <Action label="Remove" size="sm" operation="task.remove_dependency" base={{ dependency_id: d.id }} fields={[{ name: 'reason', label: 'Reason', type: 'textarea', required: true }]} /> : null}
              </Row>
            ))}
            {data.dependents.map((d) => (
              <Row key={d.id} className="flex flex-wrap items-center gap-x-3">
                <span className="text-muted">Needed by</span>
                <Link href={`/tasks/${d.id}`} className="font-semibold text-brand underline-offset-4 hover:underline"><span className="num">{d.ref}</span> {d.title}</Link>
              </Row>
            ))}
          </Section>

          {data.deadline_requests.length ? (
            <Section title="Due time requests">
              {data.deadline_requests.map((d) => (
                <Row key={d.id}>
                  <div className="flex flex-wrap items-center gap-2">
                    <Badge tone={d.state === 'pending' ? 'warn' : d.state === 'approved' ? 'ok' : 'neutral'}>{d.state}</Badge>
                    <span className="num">{d.prior_due_at ? fmtDateTime(d.prior_due_at) : 'no due time'} → {fmtDateTime(d.requested_due_at)}</span>
                    <span className="text-muted">{d.requested_by_name}</span>
                  </div>
                  <p className="mt-1 whitespace-pre-wrap">{d.reason}</p>
                  <p className="text-muted">Effect: {d.impact}</p>
                  {d.decided_by_name ? <p className="text-muted">{d.decided_by_name}{d.decision_reason ? `: ${d.decision_reason}` : ''}</p> : null}
                  {d.can_decide ? (
                    <div className="mt-2 flex flex-wrap gap-2">
                      <Action label="Approve new due time" variant="primary" operation="task.decide_deadline" base={{ deadline_request_id: d.id, outcome: 'approve' }} fields={[{ name: 'reason', label: 'Note', type: 'textarea' }]} />
                      <Action label="Refuse" operation="task.decide_deadline" base={{ deadline_request_id: d.id, outcome: 'refuse' }} fields={[{ name: 'reason', label: 'Reason', type: 'textarea', required: true }]} />
                    </div>
                  ) : null}
                </Row>
              ))}
            </Section>
          ) : null}
        </>
      ) : openHolds ? null : holds}

      </Split>
    </>
  );
}
