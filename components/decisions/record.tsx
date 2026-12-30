import type { ReactNode } from 'react';
import Link from 'next/link';
import { ArrowRight, ArrowUpRight } from 'lucide-react';
import type { Approval } from '@/lib/types';
import { peopleNames } from '@/lib/data';
import { fmtDate, fmtDateTime, fmtMoney, fmtRelative } from '@/lib/format';
import { decidedAt, papersOf } from '@/lib/decisions';
import { subjectHref } from '@/lib/labels';
import { APPROVED_USES } from '@/lib/engineering';
import { GateList, SubmissionSummary } from '@/components/decision';
import { DecisionTrack } from '@/components/decisions/track';
import { EvidenceChips } from '@/components/decisions/evidence-list';
import { requestFacts } from '@/components/home/facts';
import { Attention } from '@/components/decisions/attention';
import { Button } from '@/components/ui/button';
import { Facts, NextStep, Section, Split, StateBadge } from '@/components/ui/display';
import { Table, Td, Th, Tr } from '@/components/ui/table';
import { cn } from '@/lib/utils';

// Payload keys shown to the people deciding, in plain words.
const PAYLOAD_LABELS: Record<string, string> = {
  pm_id: 'Project owner', bid_deadline: 'Bid deadline', effort_limit: 'Permitted effort', deliverables: 'Deliverables',
  funding_needed: 'Funding needed', pursuit_allowance: 'Pursuit allowance', currency: 'Currency', outcome: 'Outcome', reason: 'Reason',
  resources: 'Resources', milestone_due: 'First milestone due', budget_amount: 'Budget', note: 'Note', basis: 'Basis',
  client_evidence: 'Client evidence', open_items: 'Open items', handover_ref: 'Handover reference', finance_reconciliation: 'Finance reconciliation',
  unresolved_obligations: 'Unresolved obligations', change_reason: 'Reason for change', schedule_effect: 'Schedule effect', cost_effect: 'Cost effect',
  pursuit_cost: 'Pursuit cost', zero_spend_confirmed: 'Zero spend confirmed', approved_use: 'Approved use', route: 'Review route',
  key: 'Setting', value: 'New value', prior_value: 'Current value', role_code: 'Role', scope_type: 'Scope', test_scope: 'Test scope',
  amount: 'Amount', mark: 'Mark of the file (SHA-256)', review_date: 'Review date', resume: 'Resume', technical_change: 'Technical scope changes', cost_change: 'Cost changes',
  mandate_ref: 'Mandate reference', valid_until: 'Ends', duties: 'Duties', readiness_note: 'Readiness note',
};
// Payload keys that name a person, shown by name.
const PERSON_LABELS: Record<string, string> = {
  pm_id: 'Proposed project owner', person_id: 'Person', residual_owner_id: 'Owner of what remains', settlement_owner_id: 'Settlement owner',
  sponsor_id: 'Sponsor', reviewer_id: 'Reviewer', owner_id: 'Owner',
};
type ProposedPackage = { package_id?: string | null; code?: string; name?: string; weight?: number; baseline_quantity?: number | null; unit?: string | null; planned_start?: string | null; planned_finish?: string | null; cancel?: boolean };

function show(v: unknown): string {
  if (v === null || v === undefined || v === '') return '';
  if (typeof v === 'boolean') return v ? 'Yes' : 'No';
  if (typeof v === 'object') return JSON.stringify(v);
  const s = APPROVED_USES[String(v)] ?? String(v);
  return /^\d{4}-\d{2}-\d{2}T/.test(s) ? fmtDateTime(s) : s;
}

/**
 * One request to decide. The review desk and the record page both show it through this component, so
 * the question, the rules and the buttons are the same in both places. desk: the title is part of it
 * and everything stands in one column.
 */
export async function RequestRecord({ a, desk }: { a: Approval; desk?: boolean }) {
  const r = a.request, open = r.state === 'open', elsewhere = decidedAt(a.subject?.type, a.subject?.id);
  const canDecide = open && a.gates.some((g) => g.can_decide);
  const href = a.subject ? subjectHref(a.subject.type, a.subject.id) : null;
  const waiting = a.gates.filter((g) => g.state === 'pending' || g.state === 'held').map((g) => `${g.label ?? g.requirement}: ${g.waiting_on ?? 'no eligible approver'}`).join('; ');
  const due = a.gates.filter((g) => g.due_at && (g.state === 'pending' || g.state === 'held')).map((g) => g.due_at as string).sort()[0];
  const s = a.subject as Record<string, unknown> | null;
  const [names, { papers, closed }] = await Promise.all([peopleNames(), papersOf(a)]);
  const payload = Object.entries(a.payload ?? {}).filter(([k, v]) => PAYLOAD_LABELS[k] && !k.endsWith('_id') && show(v) !== '');
  const people = Object.entries(a.payload ?? {}).filter(([k, v]) => PERSON_LABELS[k] && typeof v === 'string' && names.has(v)).map(([k, v]): [string, string] => [PERSON_LABELS[k], names.get(v as string) ?? '']);
  const packages = Array.isArray(a.payload?.packages) ? (a.payload?.packages as ProposedPackage[]) : null;

  const proposed: Array<[string, ReactNode]> = elsewhere
    ? requestFacts(a, names).map(([k, v]): [string, ReactNode] => [k, <span key={k} className="whitespace-pre-wrap">{v}</span>])
    : [
      ...(s?.type === 'routing_change' ? ([
        ['Change', String(s.mode ?? '').replace(/_/g, ' ')], ['Project', show(s.project)], ['Authority', show(s.authority)],
        ['Technical authority', show(s.tec_holder)], ['Financial authority', show(s.fin_holder)], ['Holder', show(s.holder)],
        ['Covers for', show(s.covered)], ['From', show(s.starts_at)], ['Until', show(s.ends_at)], ['Reason', show(s.reason)],
      ] as Array<[string, string]>).filter(([, v]) => v !== '') : []),
      ...people,
      ...payload.map(([k, v]): [string, string] => [PAYLOAD_LABELS[k], k.includes('allowance') || k.includes('amount') || k === 'pursuit_cost' ? fmtMoney(v as number, (a.payload?.currency as string) ?? null) : show(v)]),
    ];

  const mineCount = open ? a.gates.filter((g) => g.can_decide).length : 0;
  const track = a.gates.length > 1 || (elsewhere && !canDecide) ? (
    <>
      <DecisionTrack gates={a.gates} open={open} />
      {mineCount > 1 ? <p className="mt-2 text-sm text-muted">You give one of these answers. The other needs a different person.</p> : null}
    </>
  ) : null;
  const said = open ? (canDecide ? (elsewhere ? 'Decide beside the papers and figures of this request.' : 'Decide this request.') : 'Waiting for a decision.') : r.close_reason ?? null;

  // always there: the papers, or a plain word that there are none and where to look
  const record = elsewhere ?? href;
  const evidence = (
    <Section title="Evidence" count={papers.length}>
      <div className="space-y-3 px-4 py-4 text-sm sm:px-5">
        {papers.length ? <EvidenceChips docs={papers} /> : <p>{closed ? 'You may not open the papers of this request.' : a.subject?.submission ? 'No evidence was attached to this delivery.' : 'No paper is attached to the request itself.'}</p>}
        {papers.length && closed ? <p className="text-muted">{closed} more {closed === 1 ? 'paper is' : 'papers are'} not open to you.</p> : null}
        {record && a.subject ? <p className="text-muted">{papers.length ? 'Everything else is on the record: ' : 'See what the record holds: '}<Link href={record} className="font-semibold text-brand underline-offset-4 hover:underline">{[a.subject.ref, a.subject.name].filter(Boolean).join(' ') || r.title}</Link></p> : null}
      </div>
    </Section>
  );

  const main = (
    <>
      {elsewhere ? null : <Section title={canDecide ? 'Your decision' : 'Decision gates'} count={canDecide ? undefined : a.gates.length}><GateList approval={a} /></Section>}
      {proposed.length ? (
        <Section title="What is proposed">
          <Facts items={proposed} />
        </Section>
      ) : null}
      {packages ? (
        <Section title="Proposed work packages" count={packages.length}>
          <Table label="Proposed work packages" minWidth="26rem" head={<><Th>Package</Th><Th num>Weight</Th><Th num>Quantity</Th><Th>Planned</Th></>}>
            {packages.map((w, i) => (
              <Tr key={w.package_id ?? i}>
                <Td><span className="num text-muted">{w.code}</span> {w.name}{w.cancel ? <span className="font-semibold text-danger"> · removed from scope</span> : !w.package_id ? <span className="font-semibold"> · new</span> : null}</Td>
                <Td num>{w.cancel ? '0' : w.weight}%</Td>
                <Td num>{w.baseline_quantity != null ? `${w.baseline_quantity} ${w.unit ?? ''}` : ''}</Td>
                <Td className="num">{[w.planned_start, w.planned_finish].filter(Boolean).map((d) => fmtDate(d as string)).join(' to ')}</Td>
              </Tr>
            ))}
          </Table>
        </Section>
      ) : null}
      {a.subject?.submission ? <Section title="Submitted work"><SubmissionSummary approval={a} papers={false} /></Section> : null}
      {desk ? null : evidence}
    </>
  );
  const about = (
    <Section title="Request">
      <Facts
        items={[
          ['Requested by', r.requested_by],
          ['Requested', fmtDateTime(r.requested_at)],
          ['Concerns', href && a.subject ? <Link key="s" href={href} className="font-semibold text-brand underline-offset-4 hover:underline">{a.subject.ref ?? ''} {a.subject.name ?? ''}</Link> : (a.subject?.name ?? null)],
          ['Revision decided', r.subject_revision !== null ? String(r.subject_revision) : null],
          ['Control', r.action?.control],
          r.closed_at ? ['Closed', fmtDateTime(r.closed_at)] : null,
        ]}
      />
    </Section>
  );

  if (!desk) {
    const step = (
      <NextStep mine={canDecide} idle={!open} text={said} holder={open && !canDecide ? waiting : null}>
        {track ? <div className="w-full max-w-4xl">{track}</div> : null}
      </NextStep>
    );
    return <><Attention on={canDecide}>{step}</Attention><Split side={about}>{main}</Split></>;
  }

  const head = (
    <header className={cn('relative overflow-hidden rounded-lg px-5 py-4', canDecide ? 'on-chrome pl-6 shadow-raised before:absolute before:inset-y-0 before:left-0 before:w-1 before:bg-gold' : 'card')}>
      <div className="flex flex-wrap items-center justify-between gap-x-4 gap-y-1">
        <p className={cn('text-sm font-medium', canDecide ? 'text-gold' : 'text-muted')}>{canDecide ? 'Your decision' : open ? 'With somebody else' : 'Decided'}</p>
        <Link href={`/approvals/${r.id}`} className="tap inline-flex items-center gap-1 text-sm font-semibold text-brand underline-offset-4 hover:underline">Full record<ArrowUpRight className="size-4" aria-hidden="true" /></Link>
      </div>
      <h2 className="mt-1 text-[1.375rem] leading-tight tracking-[-0.015em] break-words">{r.title}</h2>
      <p className="mt-1.5 flex flex-wrap items-center gap-x-3 gap-y-1 text-sm text-muted">
        {canDecide ? null : <StateBadge kind="approval" state={r.state} />}
        <span className="num">{r.ref}</span>
        <span>{r.action?.title ?? r.action_code}</span>
        <span>Asked by {r.requested_by}</span>
        {due ? <span className={cn('num', new Date(due) < new Date() ? 'font-semibold text-danger' : '')} title={fmtDateTime(due)}>Review target {fmtRelative(due)}</span> : null}
      </p>
      {!open && r.close_reason ? <p className="mt-2 text-sm">{r.close_reason}</p> : null}
      {track ? <div className="mt-4">{track}</div> : null}
      {elsewhere ? (
        <div className="mt-4 flex flex-wrap items-center gap-x-4 gap-y-2">
          <Button asChild variant={canDecide ? 'primary' : 'secondary'}><Link href={elsewhere}>{canDecide ? 'Open and decide' : 'Open the record'}<ArrowRight aria-hidden="true" /></Link></Button>
          {canDecide ? <p className="text-sm text-muted">{said}</p> : null}
        </div>
      ) : null}
    </header>
  );
  return <div className="flex min-w-0 flex-col gap-5 [&>*]:mb-0"><Attention on={canDecide}>{head}</Attention>{main}<div className="@container"><div className="grid items-start gap-5 @3xl:grid-cols-2">{evidence}{about}</div></div></div>;
}
