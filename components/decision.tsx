import Link from 'next/link';
import type { Approval, Gate, HistoryEvent } from '@/lib/types';
import { fmtDateTime, fmtRelative } from '@/lib/format';
import { BASIS_LABELS, stateLabel } from '@/lib/labels';
import { eventText } from '@/lib/events';
import { Action, type FieldSpec } from '@/components/action';
import { LiveBadge, Empty } from '@/components/ui/display';
import { FileLink } from '@/components/file-link';

/** Fields a decision needs, by what is being decided. */
function decisionFields(approval: Approval): { approve: FieldSpec[]; ret: FieldSpec[] } {
  const approve: FieldSpec[] = [];
  const ret: FieldSpec[] = [
    { name: 'reason', label: 'What must be corrected', type: 'textarea', required: true, help: 'Name the criterion that was not met. The author sees this text.' },
  ];
  const sub = approval.subject?.submission;
  if (approval.subject?.type === 'task') {
    if (sub?.quantity_claimed !== null && sub?.quantity_claimed !== undefined) {
      approve.push({
        name: 'quantity_accepted', label: `Accepted quantity${approval.subject.unit ? ` (${approval.subject.unit})` : ''}`, type: 'number', required: true, into: 'extra',
        help: `Reported: ${sub.quantity_claimed}. Only the accepted quantity counts as progress.`, defaultValue: String(sub.quantity_claimed),
      });
    }
    if (sub?.fraction_claimed !== null && sub?.fraction_claimed !== undefined) {
      approve.push({
        name: 'fraction_accepted', label: 'Accepted milestone completion (%)', type: 'number', required: true, into: 'extra', scale: 0.01,
        help: `Reported: ${Math.round(sub.fraction_claimed * 1000) / 10}%.`, defaultValue: String(Math.round(sub.fraction_claimed * 1000) / 10),
      });
    }
    ret.push({ name: 'correction_due', label: 'Correction due', type: 'datetime', required: true, into: 'extra' });
  }
  if (approval.subject?.type === 'renewal_case') {
    approve.push({
      name: 'correct_holder', label: 'The holder, number, scope and dates match the replacement document', type: 'checkbox', into: 'extra',
      help: 'Approving puts the new date in force and schedules the next renewal.',
    });
    ret.push({ name: 'correction_due', label: 'Correction due', type: 'datetime', required: true, into: 'extra' });
  }
  if (approval.subject?.type === 'submittal') {
    approve.push({ name: 'conditions', label: 'Conditions of the approval', type: 'textarea', into: 'extra', help: 'Required when the model has exceptions.' });
  }
  approve.push({ name: 'reason', label: approval.subject?.type === 'submittal' ? 'Note' : 'Conditions or note', type: 'textarea', help: 'Optional. Recorded with the decision.' });
  return { approve, ret };
}

export function GateList({ approval }: { approval: Approval }) {
  const { approve, ret } = decisionFields(approval);
  const open = approval.request.state === 'open';
  return (
    <ul>
      {approval.gates.map((g) => (
        <GateRow key={g.id} gate={g} open={open} revision={approval.request.subject_revision} approve={approve} ret={ret} mayRefuse={approval.subject?.type !== 'renewal_case'} />
      ))}
    </ul>
  );
}

function GateRow({ gate, open, revision, approve, ret, mayRefuse }: { gate: Gate; open: boolean; revision: number | null; approve: FieldSpec[]; ret: FieldSpec[]; mayRefuse: boolean }) {
  const s = stateLabel('gate', gate.state);
  const base = { gate_id: gate.id, expected_revision: revision };
  return (
    <li className={`border-b border-rule px-4 py-3 ${gate.can_decide && open ? 'relative before:absolute before:inset-y-3 before:left-0 before:w-[3px] before:rounded-r-full before:bg-gold' : ''}`}>
      <div className="flex flex-wrap items-center gap-x-3 gap-y-1">
        <p className="font-semibold">{gate.label ?? gate.requirement}</p>
        <LiveBadge tone={s.tone} label={s.label} />
        {gate.due_at && (gate.state === 'pending' || gate.state === 'held') ? (
          <span className="num text-sm text-muted" title={fmtDateTime(gate.due_at)}>review target {fmtRelative(gate.due_at)}</span>
        ) : null}
      </div>
      {gate.decided_by ? (
        <p className="mt-1 text-sm text-muted">
          {gate.decided_by}
          {gate.on_behalf_of ? ` (covering for ${gate.on_behalf_of})` : ''} · {fmtDateTime(gate.decided_at)}
          {gate.route_basis && BASIS_LABELS[gate.route_basis] ? ` · ${BASIS_LABELS[gate.route_basis]}` : ''}
        </p>
      ) : null}
      {gate.reason ? <p className="mt-1 text-sm">{gate.reason}</p> : null}
      {gate.state === 'held' ? <p className="mt-1 text-sm font-semibold text-danger">{gate.hold_reason ?? 'Held for an independent decision.'}</p> : null}
      {(gate.state === 'pending' || gate.state === 'held') && !gate.can_decide ? (
        <p className="mt-1 text-sm text-muted">
          With {gate.waiting_on ?? 'no eligible approver. Management has been alerted'}
          {gate.why_not && open ? `. ${gate.why_not}` : ''}
        </p>
      ) : null}
      {gate.can_decide && open ? (
        <div className="mt-3 flex flex-wrap gap-2">
          <Action label="Approve" variant="primary" operation="approval.decide" base={{ ...base, outcome: 'approve' }} fields={approve}
            description="Your decision applies to exactly this revision and is recorded under your name." />
          <Action label="Return for correction" operation="approval.decide" base={{ ...base, outcome: 'return' }} fields={ret} />
          {mayRefuse ? (
            <Action label="Refuse" variant="danger" operation="approval.decide" base={{ ...base, outcome: 'refuse' }}
              fields={[{ name: 'reason', label: 'Reason for refusal', type: 'textarea', required: true }]}
              description="A refusal ends this request. Use Return for correction when the author can fix it." />
          ) : null}
        </div>
      ) : null}
    </li>
  );
}

/** The submitted revision with its evidence, as the reviewer needs to see it. */
export function SubmissionSummary({ approval, papers = true }: { approval: Approval; /** false where the page lists the papers itself */ papers?: boolean }) {
  const sub = approval.subject?.submission;
  if (!sub) return null;
  return (
    <div className="border-b border-rule px-4 py-3 text-sm">
      <p className="num text-muted">Revision R{String(sub.revision).padStart(2, '0')} · submitted {fmtDateTime(sub.submitted_at)}</p>
      <p className="mt-1 whitespace-pre-wrap">{sub.summary}</p>
      {sub.unresolved_exceptions ? <p className="mt-2"><span className="font-semibold">Unresolved: </span>{sub.unresolved_exceptions}</p> : null}
      {sub.quantity_claimed !== null ? <p className="num mt-2">Reported quantity: {sub.quantity_claimed} {approval.subject?.unit ?? ''}</p> : null}
      {sub.fraction_claimed !== null ? <p className="num mt-2">Reported milestone completion: {Math.round(sub.fraction_claimed * 1000) / 10}%</p> : null}
      {approval.subject?.acceptance_checklist ? (
        <div className="mt-2">
          <p className="font-semibold">Acceptance checklist</p>
          <p className="whitespace-pre-wrap text-muted">{approval.subject.acceptance_checklist}</p>
        </div>
      ) : null}
      {papers ? <p className="mt-2 font-semibold">Evidence</p> : null}
      {!papers ? null : sub.evidence.length === 0 ? <p className="text-muted">No evidence was attached.</p> : (
        <ul>
          {sub.evidence.map((e) => (
            <li key={e.revision_id} className="flex min-h-11 flex-wrap items-center gap-x-3">
              <Link href={`/documents/${e.document_id}`} className="font-semibold text-brand underline-offset-4 hover:underline">
                <span className="num">{e.ref}</span> {e.title} {e.label ? `(${e.label})` : ''}
              </Link>
              <FileLink revisionId={e.revision_id} title={`${e.ref} ${e.title}`} />
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}

export function History({ events }: { events: HistoryEvent[] }) {
  if (!events?.length) return <Empty>No recorded events.</Empty>;
  return (
    // the codes are for checks and audits; most readers need only what happened
    <div className="group px-4 pt-1 pb-4">
      <label className="flex min-h-11 w-fit cursor-pointer items-center gap-2 text-sm text-muted print:hidden"><input type="checkbox" className="codes" />Show codes</label>
    <ol className="pt-1">
      {events.map((e) => (
        <li key={e.seq} className="relative ml-1 border-l border-rule pb-4 pl-5 text-sm last:border-transparent last:pb-0">
          <span aria-hidden="true" className="absolute top-1.5 -left-[4.5px] size-2 rounded-full bg-control ring-4 ring-paper" />
          <p>
            <span className="font-semibold">{e.actor ?? 'The platform'}</span> {eventText(e.action)}
            {e.on_behalf_of ? <span className="text-muted"> for {e.on_behalf_of}</span> : null}
            <span className="num text-muted"> · {fmtDateTime(e.at)}</span>
          </p>
          <p className="hidden text-muted group-has-[.codes:checked]:block">
            <span className="num">{e.action}</span>
            {e.from || e.to ? ` · ${e.from ?? 'new'} → ${e.to ?? e.from}`.replace(/_/g, ' ') : ''}
            {e.revision !== null && e.revision !== undefined ? ` · revision ${e.revision}` : ''}
          </p>
          {e.reason ? <p className="whitespace-pre-wrap">{e.reason}</p> : null}
        </li>
      ))}
    </ol>
    </div>
  );
}
