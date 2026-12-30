import Link from 'next/link';
import type { ReactNode } from 'react';
import { fmtDate, fmtDateTime, fmtNumber } from '@/lib/format';
import type { ProjectChoices } from '@/lib/data';
import { KIND_SHORT, STAGES, CHECK_KINDS, ENVIRONMENTS, opts, resultOf, type Blocker, type Can, type CheckOption, type DefectBrief, type Doc, type Impact, type InspectionBrief, type Quantities } from '@/lib/engineering';
import type { Option, FieldSpec } from '@/components/action';
import { Action } from '@/components/action';
import { FileLink } from '@/components/file-link';
import { Badge, Empty, Row, RowLink, StateBadge } from '@/components/ui/display';

export const LINK = 'font-semibold text-brand underline-offset-4 hover:underline';

/** A cited document with its files one click away, beside the record. Both appear only to someone who may open it. */
export function DocRef({ doc, files = true }: { doc: Doc | null; files?: boolean }) {
  if (!doc) return null;
  if (!doc.readable) return <span className="num">{doc.ref} <span className="text-muted">(restricted)</span></span>;
  return (
    <span className="inline-flex flex-wrap items-center gap-x-3">
      <Link className={LINK} href={`/documents/${doc.id}`}><span className="num">{doc.ref}</span> {doc.title}{doc.label ? <span className="num"> {doc.label}</span> : null}</Link>
      {files && doc.revision_id ? <FileLink revisionId={doc.revision_id} title={`${doc.ref} ${doc.title}`} /> : null}
    </span>
  );
}

/** What stops the work, who can clear it and by when. */
export function Blockers({ items, clear }: { items: Blocker[]; clear?: ReactNode }) {
  if (!items.length) return clear ? <p className="px-4 py-3 text-sm font-semibold text-ok">{clear}</p> : null;
  return (
    <ul>
      {items.map((b, i) => (
        <Row as="li" key={i}>
          <span className="font-semibold">{b.text}</span>
          <span className="block text-muted">{b.who ? `With ${b.who}` : 'Nobody is named'}{b.due ? <span className="num"> · expected {fmtDate(b.due)}</span> : null}</span>
        </Row>
      ))}
    </ul>
  );
}

export function blockedText(items: Blocker[]): ReactNode {
  if (!items.length) return <Badge tone="ok">Ready</Badge>;
  return <span className="text-danger">{items[0].text}{items[0].who ? ` (${items[0].who})` : ''}{items.length > 1 ? `, and ${items.length - 1} more` : ''}</span>;
}

export function InspectionRow({ x, project }: { x: InspectionBrief; project?: string }) {
  const late = !x.result && x.state !== 'pending' && x.state !== 'cancelled' && new Date(x.planned_at).getTime() < Date.now();
  return (
    <RowLink
      href={`/quality/inspections/${x.id}`} emphasis={x.state === 'pending' || late} refText={[x.ref, project, x.attempt > 1 ? `attempt ${x.attempt}` : null].filter(Boolean).join(' · ')} title={x.check}
      meta={<><span>{STAGES[x.stage]}</span>{x.where ? <span>{x.where}</span> : null}{x.quantity !== null ? <span className="num">{fmtNumber(x.quantity)} {x.unit}</span> : null}<span>Reviewer {x.reviewer}</span></>}
      right={<><StateBadge kind="inspection" state={resultOf(x)} /><span className={late ? 'num font-semibold text-danger' : 'num text-muted'}>{fmtDateTime(x.performed_at ?? x.planned_at)}</span></>}
    />
  );
}

export function DefectRow({ x, project }: { x: DefectBrief; project?: string }) {
  return (
    <RowLink
      href={`/quality/defects/${x.id}`} emphasis={x.urgent && !x.closed_at} refText={[x.ref, project].filter(Boolean).join(' · ')} title={x.title}
      meta={<><span>{x.location}</span><span>With {x.state === 'ready' ? x.verifier ?? 'nobody' : x.lead ?? 'nobody'}</span>{x.holds && !x.closed_at ? <span className="font-semibold text-danger">Holds {x.holds}</span> : null}</>}
      right={<>{x.urgent && !x.closed_at ? <Badge tone="danger">Urgent</Badge> : null}<StateBadge kind="defect" state={x.state} />{x.residual ? <Badge tone="gold">Agreed open item</Badge> : null}<span className="num text-muted">{fmtDate(x.closed_at ?? x.reported_at)}</span></>}
    />
  );
}

const SETTLES: Record<string, string> = { document: 'It is settled when a corrected revision is released.', inspection: 'It is settled when the retest is accepted.' };

export function Impacts({ items, can, empty }: { items: Impact[]; can: Can; empty?: string }) {
  if (!items.length) return empty ? <Empty>{empty}</Empty> : null;
  return (
    <ul>
      {items.map((m) => {
        const done = Boolean(m.settled_at);
        const mayAssess = can.member && !done && (m.state === 'awaiting' || can.checker);
        return (
          <Row as="li" key={m.id}>
            <div className="flex flex-wrap items-center gap-2">{done ? <Badge tone="ok">Settled</Badge> : <StateBadge kind="impact" state={m.state} />}<span className="font-semibold">{m.label}</span></div>
            <p className="mt-1 text-muted">{m.cause_text}</p>
            {m.reason ? <p className="mt-1">{m.reason}{m.assessed_by_name ? <span className="text-muted"> · {m.assessed_by_name}</span> : null}</p> : null}
            {m.settled_note ? <p className="mt-1">{m.settled_note}</p> : null}
            {!done && m.state === 'affected' && SETTLES[m.target_kind] ? <p className="mt-1 text-muted">{SETTLES[m.target_kind]}</p> : null}
            {mayAssess || (!done && m.state === 'affected' && (can.manager || can.checker) && !SETTLES[m.target_kind]) ? (
              <div className="mt-2 flex flex-wrap gap-2">
                {mayAssess ? (
                  <Action label={m.state === 'awaiting' ? 'Assess' : 'Change the assessment'} size="sm" operation="impact.assess" base={{ impact_id: m.id }} title={m.label} fields={[
                    { name: 'outcome', label: 'Is it affected?', type: 'select', required: true, options: [{ value: 'affected', label: 'Affected: it must change or be checked again' }, { value: 'unaffected', label: 'Not affected' }] },
                    { name: 'reason', label: 'Reason', type: 'textarea', required: true },
                  ]} />
                ) : null}
                {m.state === 'affected' && (can.manager || can.checker) && !SETTLES[m.target_kind] ? <Action label="Settle" size="sm" operation="impact.settle" base={{ impact_id: m.id }} fields={[{ name: 'note', label: 'What was done', type: 'textarea', required: true }]} /> : null}
              </div>
            ) : null}
          </Row>
        );
      })}
    </ul>
  );
}

export function QuantityLine({ label, q, unit }: { label: string; q: Quantities; unit: string }) {
  return (
    <p className="num text-sm">
      <span className="font-semibold">{label}: </span>
      {fmtNumber(q.accepted)} accepted of {fmtNumber(q.presented)} presented {unit}
      {q.held > 0 ? <span className="font-semibold text-danger"> · {fmtNumber(q.held)} held</span> : null}
      {q.rejected > 0 ? <span className="font-semibold text-danger"> · {fmtNumber(q.rejected)} rejected</span> : null}
    </p>
  );
}

/** Uploads one file into the project and sends it as the cited document. */
export const upload = (projectId: string, target: string, label: string, cls: string, o: { required?: boolean; help?: string; name?: string } = {}): FieldSpec => ({
  name: o.name ?? `${target}_file`, label, type: 'files', required: o.required, help: o.help, register: { target, fixedClass: cls, project_id: projectId, single: true },
});
export const packageField = (packages: Option[], v?: string | null, required = false): FieldSpec => ({ name: 'package_id', label: 'Work package', type: 'select', required, options: packages, defaultValue: v ?? '' });
export const pick = (name: string, label: string, options: Option[], o: Partial<FieldSpec> = {}): FieldSpec => ({ name, label, type: 'select', options, ...o });
export const text = (name: string, label: string, v?: string | number | null, o: Partial<FieldSpec> = {}): FieldSpec => ({ name, label, defaultValue: v === null || v === undefined ? '' : String(v), ...o });
export const note = (label: string, required = true, name = 'note', help?: string): FieldSpec => ({ name, label, type: 'textarea', required, help });

export const packageOptions = (packages: Array<{ id: string; code: string; name: string }>): Option[] => packages.map((w) => ({ value: w.id, label: `${w.code} ${w.name}` }));

/** One request button per check, so each asks only for the notice and quantity that check needs. */
export function RequestInspection({ checks, base, unit, points, label = 'Request inspection' }: { checks: CheckOption[]; base: Record<string, unknown>; unit?: string | null; points?: Option[]; label?: string }) {
  return (
    <>
      {checks.map((c) => (
        <Action
          key={c.value} label={`${label}: ${c.label}`} size="sm" operation="inspection.request" base={{ ...base, quality_point_id: c.value }} redirectTo="/quality/inspections/{inspection_id}"
          description={`${c.notice_hours ? `At least ${c.notice_hours} hours of notice are needed. ` : ''}Asking for an inspection releases nothing.`}
          fields={[
            { name: 'planned_at', label: 'Planned visit', type: 'datetime', required: true },
            ...(unit ? [{ name: 'quantity', label: `Quantity presented (${unit})`, type: 'number', required: true } as FieldSpec] : []),
            ...(points ? [{ name: 'point_ids', label: 'Positions to inspect', type: 'multiselect', required: true, options: points } as FieldSpec] : []),
            ...(!unit && !points ? [{ name: 'location', label: 'Place or system', required: true } as FieldSpec] : []),
            ...(c.witness ? [note(`How ${c.witness} was given notice`, true, 'notice_evidence')] : []),
          ]}
        />
      ))}
    </>
  );
}

export function ReportDefect({ projectId, choices, base = {}, label = 'Report a defect', variant, size }: { projectId: string; choices: Pick<ProjectChoices, 'packages' | 'activities'>; base?: Record<string, unknown>; label?: string; variant?: 'primary' | 'secondary'; size?: 'sm' }) {
  return (
    <Action
      label={label} variant={variant} size={size} operation="defect.report" base={{ project_id: projectId, ...base }} redirectTo="/quality/defects/{defect_id}"
      description="State what you saw. The cause can stay open. If anyone is in danger, stop the work and call for help first."
      fields={[
        { name: 'title', label: 'What is wrong', required: true },
        { name: 'location', label: 'Exact place', required: true },
        note('What you observed', true, 'observation'),
        { name: 'urgent', label: 'It is unsafe or getting worse', type: 'checkbox' },
        { name: 'observed_at', label: 'When you saw it', type: 'datetime', help: 'Leave empty for now.' },
        upload(projectId, 'document_id', 'Photo or record', 'FILE.A56'),
        ...(base.package_id || base.point_id || base.lot_id ? [] : [packageField(choices.packages)]),
        { name: 'criterion', label: 'Requirement it breaks', help: 'If you know it.' },
        pick('successor_id', 'Later work that must wait', choices.activities.filter((a) => a.open)),
      ]}
    />
  );
}

export function qualityFields(projectId: string, choices: ProjectChoices, checkers: Option[], v?: Partial<Record<string, unknown>>): FieldSpec[] {
  const s = (k: string) => (v?.[k] === null || v?.[k] === undefined ? '' : String(v[k]));
  return [
    packageField(choices.packages, s('package_id'), true),
    text('code', 'Code', s('code'), { required: true, help: 'Unique in this project, for example Q-03.' }),
    text('title', 'What is checked', s('title'), { required: true }),
    pick('stage', 'When', opts(STAGES), { required: true, defaultValue: s('stage') }),
    pick('kind', 'Type', opts(CHECK_KINDS), { required: true, defaultValue: s('kind') || 'hold' }),
    text('criterion', 'Acceptance criterion', s('criterion'), { type: 'textarea', required: true }),
    pick('reviewer_id', 'Independent reviewer', checkers, { required: true, defaultValue: s('reviewer_id'), help: checkers.length ? undefined : 'Nobody holds the reviewer role on this project yet.' }),
    pick('activity_id', 'Activity being checked', choices.activities, { defaultValue: s('activity_id') }),
    pick('successor_id', 'Later activity that waits for it', choices.activities, { defaultValue: s('successor_id') }),
    pick('requirement_id', 'Requirement', choices.requirements, { defaultValue: s('requirement_id') }),
    pick('method_document_id', 'Approved method', choices.documents, { defaultValue: s('method_document_id') }),
    text('unit', 'Unit of the measured value', s('unit'), { help: 'Leave empty when nothing is measured.' }),
    text('notice_hours', 'Notice needed (hours)', s('notice_hours') || '0', { type: 'number' }),
    text('witness_party', 'Party that must be invited', s('witness_party'), { help: 'For example the client or the consultant.' }),
    text('witness_absence_rule', 'What the agreement says if they do not attend', s('witness_absence_rule'), { type: 'textarea' }),
    { name: 'needs_instrument', label: 'A calibrated instrument is needed', type: 'checkbox', defaultValue: v?.needs_instrument === true },
    pick('environment', 'Where it must be done', opts(ENVIRONMENTS), { defaultValue: s('environment'), help: 'Left empty: the workshop for a factory check, on site for the rest.' }),
    text('sampling_plan', 'Sampling plan', s('sampling_plan'), { type: 'textarea' }),
  ];
}

export const checkLine = (q: { kind: string; stage: string }) => `${KIND_SHORT[q.kind] ?? ''} · ${STAGES[q.stage] ?? ''}`;
