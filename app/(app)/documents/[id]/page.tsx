import Link from 'next/link';
import { notFound } from 'next/navigation';
import { getMe } from '@/lib/session';
import { read } from '@/lib/core/queries';
import { peopleNames, linkedRecords } from '@/lib/data';
import { createClient } from '@/lib/supabase/server';
import { fmtDateTime } from '@/lib/format';
import { subjectHref } from '@/lib/labels';
import type { HistoryEvent } from '@/lib/types';
import { APPROVED_USES, opts, PURPOSES } from '@/lib/engineering';
import { LINK } from '@/components/engineering/shared';
import { BasisSection, documentBasis } from '@/components/engineering/document-basis';
import { documentReadings } from '@/components/assist/document-readings';
import { ProjectLink } from '@/components/project-link';
import { Action, type Option } from '@/components/action';
import { History } from '@/components/decision';
import { FileLink } from '@/components/file-link';
import { Badge, Empty, Facts, Notice, PageHeader, Row, Section, Split, StateBadge } from '@/components/ui/display';
import { StepPanel } from '@/components/buying/steps';

export const metadata = { title: 'Record' };

type Revision = {
  id: string; rev_no: number | null; label: string; state: string; change_reason: string | null; approved_use: string | null;
  source_revision: string | null; author_id: string; author_name: string | null; created_at: string; frozen_at: string | null;
  decided_at: string | null; is_current: boolean;
  files: Array<{ id: string; filename: string; size_bytes: number | null; mime_type: string | null; state: string }>;
  review: { id: string; ref: string; state: string; action_code: string } | null;
};
type Issue = {
  id: string; ref: string; purpose: string; channel: string; zone: string | null; export_name: string; issued_at: string; status: string;
  status_reason: string | null; issuer_name: string | null; revision_label: string | null;
  recipients: Array<{ id: string; name: string | null; internal: boolean; ack_required: boolean; acknowledged_at: string | null; recall_state: string | null; is_me: boolean }>;
};
type DocumentDetail = {
  document: {
    id: string; ref: string; title: string; filing_class_code: string; access_class: string; status: string; kind: string;
    owner_id: string; owner_name: string | null; originating_party: string | null; external_ref: string | null; received_at: string | null;
    created_at: string; current_revision_id: string | null; on_hold: boolean;
    class: { code: string; label: string; contents: string | null } | null;
    project: { id: string; ref: string; name: string } | null; process: { id: string; name: string } | null;
  };
  revisions: Revision[];
  issues: Issue[];
  links: Array<{ entity_type: string; entity_id: string; purpose: string | null; revision_id: string | null; label: string | null }>;
  holds: Array<{ id: string; reason: string; placed_by_name: string | null; placed_at: string; released_at: string | null; release_reason: string | null }>;
  history: HistoryEvent[];
  can: Record<string, boolean>;
};

const ROUTES: Option[] = [
  { value: 'check', label: 'Independent check by a named colleague' },
  { value: 'check_release', label: 'Independent check, then technical release' },
  { value: 'tec', label: 'Technical authority' },
  { value: 'fin', label: 'Financial authority' },
  { value: 'tec_fin', label: 'Technical and financial authority' },
  { value: 'mgt', label: 'Management' },
];
const ACCESS: Record<string, string> = { TEAM: 'Project or process team', COST: 'Finance and management', LIMITED: 'Named people and management' };

const nameOfUse = (v: string) => APPROVED_USES[v] ?? v;

export default async function DocumentPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const me = await getMe();
  const data = await read<DocumentDetail | null>('get_document', { p_id: id });
  if (!data) notFound();
  const { document: d, can } = data;
  const technical = Boolean(d.project) && ['FILE.A20', 'FILE.A21', 'FILE.A22', 'FILE.A23', 'FILE.A24', 'FILE.A26', 'FILE.A58'].includes(d.filing_class_code);
  const basis = technical && d.status === 'active' ? await documentBasis(d.id) : null;
  const names = await peopleNames();
  const supabase = await createClient();
  const { data: classes } = can.reclassify ? await supabase.from('filing_classes').select('code, short_code, label').order('code') : { data: [] };
  const [{ data: grants }, { data: linkTasks }] = await Promise.all([
    supabase.from('access_grants').select('id, person_id, purpose, valid_until, granted_by').eq('document_id', d.id).is('revoked_at', null),
    can.new_revision && d.project ? supabase.from('tasks').select('id, ref, title').eq('project_id', d.project.id).eq('kind', 'controlled')
      .in('state', ['requested', 'assigned', 'ready', 'active', 'blocked', 'review', 'correction']).order('updated_at', { ascending: false }).limit(100) : Promise.resolve({ data: [] }),
  ]);
  const linked = await linkedRecords(data.links);
  const taskOptions: Option[] = (linkTasks ?? []).map((t) => ({ value: t.id as string, label: `${t.ref} ${t.title}` }));
  const people: Option[] = [...names.entries()].filter(([pid]) => pid !== me.person.id).map(([value, label]) => ({ value, label })).sort((a, b) => a.label.localeCompare(b.label));
  const current = data.revisions.find((r) => r.is_current) ?? null;
  const working = data.revisions.find((r) => ['draft', 'submitted', 'returned'].includes(r.state)) ?? null;
  const submittable = data.revisions.find((r) => r.state === 'draft' && r.author_id === me.person.id) ?? (can.submit ? data.revisions.find((r) => r.state === 'draft') ?? null : null);
  const myAcks = data.issues.filter((i) => i.status === 'current').flatMap((i) => i.recipients.filter((r) => r.is_me && r.ack_required && !r.acknowledged_at).map((r) => ({ issue: i, recipient: r })));
  const openHold = data.holds.find((h) => !h.released_at) ?? null;

  const readings = d.status === 'active' ? await documentReadings({ documentId: d.id, projectId: d.project?.id ?? null, classCode: d.filing_class_code }) : null;
  const nextText = readings?.move ? 'This record may be in the wrong place. Check it and put it where it belongs.' : d.status === 'archived' ? 'This record is archived. It stays readable and cannot be changed.'
    : myAcks.length ? 'This document was issued to you. Open it and acknowledge receipt.'
      : working?.state === 'submitted' ? `Revision ${working.label} is under review.`
        : working?.state === 'returned' ? `Revision ${working.label} was returned. Open a corrected revision.`
          : working?.state === 'draft' ? 'The working revision is a draft. Send it for review when the files are complete.'
            : current ? `Revision ${current.label} is the current ${current.state === 'approved' ? 'approved' : 'registered'} revision.` : 'No revision is approved yet.';

  return (
    <div>
      <PageHeader
        back={{ href: '/documents', label: 'Documents' }}
        kicker={`${d.ref} · ${d.filing_class_code.replace('FILE.', '')} ${d.class?.label ?? ''}`}
        title={d.title}
        state={
          <>
            {d.status === 'archived' ? <Badge>Archived</Badge> : current ? <Badge tone="ok">{current.label} current</Badge> : <Badge tone="warn">Not yet approved</Badge>}
            {d.access_class !== 'TEAM' ? <Badge tone="gold">{d.access_class === 'COST' ? 'Cost' : 'Limited'}</Badge> : null}
          </>
        }
      />
      {d.on_hold ? <Notice tone="warn" title="Preservation hold">{openHold?.reason ?? 'This record is on hold and cannot be archived.'}</Notice> : null}

      {readings?.notice}
      <StepPanel text={nextText} idle={d.status === 'archived' || (!readings?.move && !myAcks.length && !working && Boolean(current))} mine={Boolean(readings?.move) || myAcks.length > 0 || Boolean(submittable)} to={!myAcks.length && working?.state === 'submitted' && working.review && { href: `/approvals/${working.review.id}`, label: 'See the review' }}>
        {myAcks.map(({ issue, recipient }) => (
          <Action key={recipient.id} label={`Acknowledge ${issue.ref}`} operation="document.acknowledge" base={{ recipient_id: recipient.id }} variant="primary" confirm={`Confirm that you received ${issue.revision_label ?? 'this revision'} for: ${PURPOSES[issue.purpose] ?? issue.purpose}.`} />
        ))}
        {submittable ? (
          <Action
            label="Send for review" operation="document.submit" base={{ revision_id: submittable.id }} variant={myAcks.length ? 'secondary' : 'primary'}
            description="The files are frozen when you send. The decision applies to this exact revision."
            fields={[
              { name: 'route', label: 'Who decides', type: 'select', required: true, options: ROUTES, defaultValue: 'check' },
              { name: 'reviewer_id', label: 'Independent checker', type: 'person', excludePersonIds: [me.person.id], help: 'Needed for an independent check. Not the author.' },
              technical
                ? { name: 'approved_use', label: 'Approved for', type: 'select', required: true, options: opts(APPROVED_USES), help: 'It can be issued only for this use.' }
                : { name: 'approved_use', label: 'Approved for', help: 'For example: tender, information.' },
            ]}
          />
        ) : null}
        {submittable ? (
          <Action label="Add files" operation="document.add_files" base={{ revision_id: submittable.id }} fields={[{ name: 'file_ids', label: 'Files', type: 'files', required: true }]} />
        ) : null}
        {can.new_revision && !working ? (
          <Action
            label="New revision" operation="document.new_revision" base={{ document_id: d.id }}
            description={d.kind === 'incoming' ? 'Registers a newer received copy. Earlier revisions are kept.' : 'Opens a working revision. The approved revision stays current until the new one is approved.'}
            fields={[
              { name: 'file_ids', label: 'Files', type: 'files', required: d.kind === 'incoming' },
              { name: 'change_reason', label: 'What changed and why', type: 'textarea', required: true },
              ...(d.kind === 'incoming' ? [{ name: 'source_revision', label: 'Their revision' }] : []),
            ]}
          />
        ) : null}
        {can.issue && current ? (
          <Action
            label="Issue" operation="document.issue" base={{ revision_id: current.id }}
            title={`Issue ${current.label}`}
            description="Issuing for the same purpose replaces the earlier issue and starts its recall."
            fields={[
              technical
                ? { name: 'purpose', label: 'Issued for', type: 'select', required: true, options: opts(PURPOSES), help: current.approved_use ? `This revision was approved for: ${nameOfUse(current.approved_use)}.` : 'This revision has no approved use for work.' }
                : { name: 'purpose', label: 'Issued for', required: true, help: 'For example: approval, information.' },
              { name: 'channel', label: 'How it is sent', type: 'select', required: true, options: [{ value: 'platform', label: 'In this platform' }, { value: 'email', label: 'Email' }, { value: 'hand', label: 'By hand' }, { value: 'courier', label: 'Courier' }, { value: 'portal', label: 'Client portal' }] },
              { name: 'people', label: 'Colleagues who receive it', type: 'multiselect', options: people, wrap: 'person_id', appendTo: 'recipients' },
              { name: 'externals', label: 'External recipients, one per line', type: 'lines', wrap: 'external_name', appendTo: 'recipients' },
              { name: 'zone', label: 'Area or zone', help: technical ? 'Leave empty when it is valid for the whole project.' : undefined },
            ]}
          />
        ) : null}
        {readings?.actions}
        {taskOptions.length ? (
          <Action
            label="Link to a task" operation="document.link" base={{ document_id: d.id, revision_id: d.current_revision_id, entity_type: 'task' }}
            description={d.access_class === 'TEAM' ? 'The people on that task can then open this record. The link is recorded.' : 'This record stays restricted: only people already cleared for it can open it from the task.'}
            fields={[
              { name: 'entity_id', label: 'Task', type: 'select', required: true, options: taskOptions },
              { name: 'purpose', label: 'Why it is needed there', required: true },
            ]}
          />
        ) : null}
        {d.status === 'active' ? <>
          {can.grant_access ? (
            <Action
              label="Grant access" operation="access.grant" base={{ document_id: d.id }}
              description="Names one person who may read this restricted record. Every opening is logged."
              fields={[
                { name: 'person_id', label: 'Person', type: 'person', required: true, excludePersonIds: [me.person.id] },
                { name: 'purpose', label: 'Purpose', type: 'textarea', required: true },
                { name: 'valid_until', label: 'Access ends', type: 'datetime' },
              ]}
            />
          ) : null}
          {can.reclassify ? (
            <Action
              label="Refile" operation="document.reclassify" base={{ document_id: d.id }}
              description="Moves the record to another filing class. The reference stays the same."
              fields={[
                { name: 'filing_class', label: 'Filing class', type: 'select', required: true, options: (classes ?? []).map((c) => ({ value: c.code as string, label: `${c.short_code} · ${c.label}` })) },
                { name: 'reason', label: 'Reason', type: 'textarea', required: true },
              ]}
            />
          ) : null}
          {can.hold && !openHold ? <Action label="Place hold" operation="document.hold" base={{ document_id: d.id }} description="A preservation hold stops archiving until it is released." fields={[{ name: 'reason', label: 'Reason', type: 'textarea', required: true }]} /> : null}
          {can.hold && openHold ? <Action label="Release hold" operation="document.release_hold" base={{ hold_id: openHold.id }} fields={[{ name: 'reason', label: 'Reason', type: 'textarea', required: true }]} /> : null}
          {can.archive ? <Action label="Archive" operation="document.archive" base={{ document_id: d.id }} description="Archived records stay readable. Nothing is deleted." fields={[{ name: 'reason', label: 'Reason', type: 'textarea', required: true }]} /> : null}
        </> : null}
      </StepPanel>

      <Split
        side={
          <>
            <Section title="Record">
              <Facts items={[
                ['Filed under', d.class ? `${d.filing_class_code.replace('FILE.', '')} · ${d.class.label}` : d.filing_class_code],
                ['Project', d.project ? <ProjectLink key="p" project={d.project} /> : null],
                ['Process', d.process?.name],
                ['Scope', !d.project && !d.process ? 'Company records' : null],
                ['Record owner', d.owner_name],
                ['Who can read', ACCESS[d.access_class] ?? d.access_class],
                ['Type', d.kind === 'incoming' ? 'Received or factual record' : 'Luxurycon work'],
                ['Received from', d.originating_party],
                ['Their reference', d.external_ref],
                ['Registered', fmtDateTime(d.created_at)],
              ]} />
              {grants?.length ? (
                <Row>
                  <p className="text-muted">Access granted by name</p>
                  <ul>
                    {grants.map((g) => (
                      <li key={g.id as string} className="flex flex-wrap items-center gap-x-3 py-1">
                        <span className="min-w-0 flex-1"><span className="font-semibold">{names.get(g.person_id as string) ?? 'Employee'}</span> <span className="text-muted">· {g.purpose as string}{g.valid_until ? ` · until ${fmtDateTime(g.valid_until as string)}` : ''}</span></span>
                        {me.is_mgt || g.granted_by === me.person.id ? <Action label="End access" operation="access.revoke" base={{ grant_id: g.id }} size="sm" variant="quiet" confirm={`End access for ${names.get(g.person_id as string) ?? 'this person'}?`} /> : null}
                      </li>
                    ))}
                  </ul>
                </Row>
              ) : null}
              {data.links.length ? (
                <Row>
                  <p className="text-muted">Used as evidence in</p>
                  <ul>
                    {data.links.map((l, i) => {
                      const known = linked.get(l.entity_id);
                      const href = known && !known.open ? null : subjectHref(l.entity_type, l.entity_id);
                      const text = known?.text ?? l.label ?? 'Another record';
                      return <li key={i}>{href ? <Link className={LINK} href={href}>{text}</Link> : text}{l.purpose ? <span className="text-muted"> · {l.purpose}</span> : null}</li>;
                    })}
                  </ul>
                </Row>
              ) : null}
            </Section>


            <Section title="History" count={data.history.length}>
              <History events={data.history} />
            </Section>
          </>
        }
      >
        {readings?.rows}

        <Section title="Revisions" count={data.revisions.length}>
          {data.revisions.length === 0 ? <Empty>No revision is visible to you.</Empty> : data.revisions.map((r) => (
            <Row key={r.id}>
              <div className="flex flex-wrap items-center gap-2">
                <span className="num text-base font-semibold">{r.label}</span>
                <StateBadge kind="revision" state={r.state} />
                {r.is_current ? <Badge tone="ok">Current</Badge> : null}
                <span className="text-muted">{r.author_name} · <span className="num">{fmtDateTime(r.frozen_at ?? r.created_at)}</span></span>
              </div>
              {r.change_reason ? <p className="mt-1 whitespace-pre-wrap">{r.change_reason}</p> : null}
              {r.approved_use ? <p className="text-muted">Approved for: {nameOfUse(r.approved_use)}</p> : null}
              {r.source_revision ? <p className="text-muted">Their revision: {r.source_revision}</p> : null}
              {r.review ? <p className="mt-1"><Link className={LINK} href={`/approvals/${r.review.id}`}>Review {r.review.ref}</Link> <StateBadge kind="approval" state={r.review.state} /></p> : null}
              <ul className="mt-2 flex flex-col gap-1">
                {r.files.length === 0 ? <li className="text-muted">No files yet.</li> : r.files.map((f) => (
                  <li key={f.id}><FileLink fileId={f.id} name={f.filename} size={f.size_bytes} /></li>
                ))}
              </ul>
            </Row>
          ))}
        </Section>

        {data.issues.length ? (
          <Section title="Issues" count={data.issues.length}>
            {data.issues.map((i) => (
              <Row key={i.id}>
                <div className="flex flex-wrap items-center gap-2">
                  <span className="num font-semibold">{i.ref}</span>
                  <Badge tone={i.status === 'current' ? 'ok' : 'neutral'}>{i.status === 'current' ? 'Current issue' : i.status === 'superseded' ? 'Superseded' : 'Withdrawn'}</Badge>
                  <span className="text-muted">{i.revision_label} · {PURPOSES[i.purpose] ?? i.purpose} · {i.channel} · {i.issuer_name} · <span className="num">{fmtDateTime(i.issued_at)}</span></span>
                </div>
                {i.status_reason ? <p className="text-muted">{i.status_reason}</p> : null}
                <ul className="mt-2">
                  {i.recipients.map((r) => (
                    <li key={r.id} className="flex flex-wrap items-center gap-2 py-1">
                      <span className="min-w-0 flex-1">{r.name}{r.internal ? '' : ' (external)'}</span>
                      {r.acknowledged_at ? <span className="text-ok">Acknowledged <span className="num">{fmtDateTime(r.acknowledged_at)}</span></span> : r.ack_required ? <span className="text-warn">Not acknowledged</span> : <span className="text-muted">For information</span>}
                      {r.recall_state === 'pending' ? <span className="font-semibold text-danger">Old copy not yet confirmed removed</span> : r.recall_state === 'confirmed' ? <span className="text-muted">Old copy removed</span> : null}
                      {can.issue && !r.internal && r.ack_required && !r.acknowledged_at && i.status === 'current' ? (
                        <Action label="Record receipt" operation="document.acknowledge" base={{ recipient_id: r.id }} size="sm" variant="quiet" fields={[{ name: 'evidence', label: 'Evidence of receipt', type: 'textarea', required: true, help: 'Who confirmed, how and when.' }]} />
                      ) : null}
                      {r.recall_state === 'pending' && (r.is_me || can.issue) ? (
                        <Action label="Confirm old copy removed" operation="document.confirm_recall" base={{ recipient_id: r.id }} size="sm" variant="quiet" fields={[{ name: 'method', label: 'How it was removed or marked', required: true, help: 'Destroyed, returned, stamped superseded.' }]} />
                      ) : null}
                    </li>
                  ))}
                </ul>
                {can.issue && i.status === 'current' ? (
                  <div className="mt-2"><Action label="Withdraw issue" operation="document.withdraw_issue" base={{ issue_id: i.id }} size="sm" fields={[{ name: 'reason', label: 'Reason', type: 'textarea', required: true }]} /></div>
                ) : null}
              </Row>
            ))}
          </Section>
        ) : null}

        {basis ? <BasisSection id={d.id} basis={basis} ownerId={d.owner_id} /> : null}
      </Split>
    </div>
  );
}
