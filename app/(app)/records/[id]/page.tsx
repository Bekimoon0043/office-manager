import Link from 'next/link';
import { notFound } from 'next/navigation';
import { read } from '@/lib/core/queries';
import { fmtDate, fmtDateTime, fmtNumber } from '@/lib/format';
import type { Approval, EvidenceDoc, HistoryEvent } from '@/lib/types';
import { ProjectLink } from '@/components/project-link';
import { Action } from '@/components/action';
import { GateList, History } from '@/components/decision';
import { Button } from '@/components/ui/button';
import { LINK } from '@/components/engineering/shared';
import { Badge, Empty, Facts, PageHeader, Row, Section, Split, StateBadge } from '@/components/ui/display';
import { StepPanel } from '@/components/buying/steps';
import { checkForm, type CheckField } from '@/lib/forms/checks';
import { fieldLabel } from '@/lib/forms/guide';
import { CheckPanel } from '@/components/forms/check-panel';

export const metadata = { title: 'Form record' };

type FieldDef = CheckField;
type RecordDetail = {
  record: {
    id: string; ref: string; form_id: string; state: string; revision: number; data: Record<string, unknown>; notes: string | null;
    recorded_on: string; owner_name: string | null; next_owner_name: string | null; follow_up_at: string | null; reviewer_name: string | null;
    access_class: string; void_reason: string | null; submitted_at: string | null; decided_at: string | null;
    project: { id: string; ref: string; name: string } | null; process: { id: string; name: string } | null; evidence_docs: EvidenceDoc[];
  };
  definition: { id: string; code: string; title: string; grp: string; fields: FieldDef[]; review: string; control: string | null; register_code: string | null };
  review: Approval | null;
  history: HistoryEvent[];
  can: { edit: boolean; submit: boolean; void: boolean };
};

function show(f: FieldDef, v: unknown): string | null {
  if (v === null || v === undefined || v === '') return null;
  if (f.type === 'date') return fmtDate(String(v));
  if (f.type === 'timestamp') return fmtDateTime(String(v));
  if (['amount', 'nonnegative', 'positive', 'signed_amount'].includes(f.type)) return fmtNumber(Number(v), 2);
  if (f.type === 'percent') return `${fmtNumber(Number(v), 2)}%`;
  return String(v);
}

export default async function RecordPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const data = await read<RecordDetail | null>('get_form_record', { p_id: id });
  if (!data) notFound();
  const { record: r, definition: d, can } = data;
  const waiting = data.review?.gates.filter((g) => ['pending', 'held'].includes(g.state)).map((g) => `${g.label ?? g.requirement}: ${g.waiting_on ?? 'no eligible approver'}`).join('; ');
  const next = r.state === 'draft' ? 'Draft. Complete it and submit.'
    : r.state === 'returned' ? 'Returned for correction. Edit and submit again.'
      : r.state === 'submitted' ? `In review. Waiting on ${waiting || 'the reviewers'}.`
        : r.state === 'void' ? `Void. ${r.void_reason ?? ''}`
          : r.next_owner_name ? `${r.state === 'approved' ? 'Approved' : 'Recorded'}. Next action with ${r.next_owner_name}${r.follow_up_at ? ` by ${fmtDateTime(r.follow_up_at)}` : ''}.`
            : `${r.state === 'approved' ? 'Approved' : r.state === 'refused' ? 'Refused' : 'Recorded'}. No further action is named.`;

  const entry = d.fields.map((f): [string, React.ReactNode] => [fieldLabel(f.label), show(f, r.data?.[f.key])]);
  // the reviewer sees the same check as the person who filled it in
  const check = checkForm(d.id, d.fields, Object.fromEntries(Object.entries(r.data ?? {}).map(([k, v]) => [k, v === null ? '' : String(v)])));

  return (
    <div>
      <PageHeader
        back={d.register_code ? { href: `/registers/${d.register_code}`, label: `Register ${d.register_code}` } : { href: '/registers', label: 'Registers and forms' }}
        kicker={`${r.ref} · ${d.code}`}
        title={d.title}
        actions={<><StateBadge kind="record" state={r.state} />{r.access_class !== 'TEAM' ? <Badge tone="gold">{r.access_class === 'COST' ? 'Cost' : 'Limited'}</Badge> : null}</>}
      />
      <StepPanel text={next} reviews={[data.review]} decide="Check the entry and its evidence, then decide." wait={next} idle={!['draft', 'returned', 'submitted'].includes(r.state) && !(r.next_owner_name && r.state !== 'void')} mine={can.edit && ['draft', 'returned'].includes(r.state)}>
        {can.edit ? <Button asChild variant={['draft', 'returned'].includes(r.state) ? 'primary' : 'secondary'}><Link href={`/forms/${d.id}?record=${r.id}`}>Edit</Link></Button> : null}
        {can.void ? <Action label={r.state === 'draft' ? 'Discard draft' : 'Void record'} operation="form.void" base={{ record_id: r.id }} description="The record stays in the register, marked void with your reason." fields={[{ name: 'reason', label: 'Reason', type: 'textarea', required: true }]} /> : null}
      </StepPanel>

      <Split
        side={
          <>
            <Section title="Details">
              <Facts items={[
                ['Project', r.project ? <ProjectLink key="p" project={r.project} /> : null],
                ['Process', r.process?.name],
                ['Recorded on', fmtDate(r.recorded_on)],
                ['Entered by', r.owner_name],
                ['Revision', String(r.revision)],
                ['Register', d.register_code ? <Link key="g" className={LINK} href={`/registers/${d.register_code}`}>{d.register_code}</Link> : null],
              ]} />
            </Section>
            <Section title="History" count={data.history.length}><History events={data.history} /></Section>
          </>
        }
      >
        {data.review ? (
          <Section id="decision" title="Review" action={<Link className={`${LINK} tap inline-flex items-center text-sm`} href={`/approvals/${data.review.request.id}`}>{data.review.request.ref}</Link>}>
            <GateList approval={data.review} />
          </Section>
        ) : null}
        <Section title="Entry">
          {entry.some(([, v]) => v) ? <Facts items={entry} /> : r.notes || r.evidence_docs.length ? null : <Empty>Nothing is filled in yet.</Empty>}
          {check.problems.length || check.results.length ? <div className="px-4 pb-4 sm:px-5"><CheckPanel check={check} showMissing={false} /></div> : null}
          {r.notes ? <Row className="border-t border-b-0"><p className="text-muted">Notes</p><p className="whitespace-pre-wrap">{r.notes}</p></Row> : null}
          {r.evidence_docs.length ? (
            <Row className="border-t border-b-0">
              <p className="text-muted">Evidence</p>
              <ul>{r.evidence_docs.map((e) => <li key={e.revision_id}><Link className={LINK} href={`/documents/${e.document_id}`}>{e.ref} · {e.title}</Link> <span className="num text-muted">{e.label}</span></li>)}</ul>
            </Row>
          ) : null}
        </Section>
      </Split>
    </div>
  );
}
