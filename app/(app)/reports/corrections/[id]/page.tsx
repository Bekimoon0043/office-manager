import Link from 'next/link';
import type { Metadata } from 'next';
import { notFound } from 'next/navigation';
import { read } from '@/lib/core/queries';
import { fmtDate, fmtDateTime, fmtDay } from '@/lib/format';
import { RecordStep } from '@/components/engineering/record';
import { Action } from '@/components/action';
import { isId } from '@/components/stock/shared';
import { Facts, PageHeader, Section, StateBadge } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Report correction' };
type Correction = {
  correction: { id: string; ref: string; edition: number; fact: string; published_value: string; corrected_value: string; effective_on: string; reason: string; state: string; raised_by: string; raised_by_name: string; raised_at: string; reviewer_name: string | null; due_at: string | null; decided_by_name: string | null; decided_at: string | null; decision_note: string | null; source_ref: string | null };
  report: { id: string; on: string; edition: number; name: string }; document: { id: string; title: string } | null; can: { decide: boolean; assign: boolean };
};

export default async function CorrectionPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const v = isId(id) ? await read<Correction | null>('get_correction', { p_id: id }) : null;
  if (!v) notFound();
  const k = v.correction, base = { correction_id: k.id };
  return (
    <>
      <div>
        <PageHeader back={{ href: '/reports?view=fixes', label: 'Corrections' }} kicker={k.ref} title={k.fact} state={<StateBadge kind="report_fix" state={k.state} />} />
        {k.state === 'open' ? (
          <RecordStep ring={v.can.decide} mine={v.can.decide} text={v.can.decide ? 'Check the source record, then decide.' : k.reviewer_name ? 'The reviewer checks the source.' : 'Management names a reviewer.'} holder={v.can.decide ? null : k.reviewer_name}>
            {v.can.decide ? <><Action label="The report is wrong" variant="primary" operation="report.dispute_decide" base={{ ...base, outcome: 'accept' }} description="A new edition of the report names the earlier and the corrected value. Later summaries are corrected too." submitLabel="Correct the report" fields={[{ name: 'source_ref', label: 'Source that proves it', required: true, help: 'The record number or paper you checked.' }, { name: 'note', label: 'What you found', type: 'textarea', required: true }]} /><Action label="The report is right" operation="report.dispute_decide" base={{ ...base, outcome: 'decline' }} submitLabel="Keep the report" fields={[{ name: 'note', label: 'What you found', type: 'textarea', required: true }, { name: 'source_ref', label: 'Source you checked' }]} /></> : null}
            {v.can.assign ? <Action label="Name another reviewer" operation="report.dispute_assign" base={base} fields={[{ name: 'reviewer_id', label: 'Reviewer', type: 'person', required: true, excludePersonIds: [k.raised_by] }, { name: 'reason', label: 'Reason', type: 'textarea', required: true }]} /> : null}
          </RecordStep>
        ) : null}
      </div>
      <Section title="The two versions" className="mb-5">
        <div className="grid border-b border-rule sm:grid-cols-2"><div className="px-4 py-4 sm:border-r sm:border-rule"><p className="text-sm text-muted">The report says</p><p className="mt-1 text-lg font-semibold">{k.published_value}</p></div><div className="border-t border-rule px-4 py-4 sm:border-t-0"><p className="text-sm text-muted">{k.raised_by_name} says</p><p className="mt-1 text-lg font-semibold">{k.corrected_value}</p></div></div>
        <Facts items={[['Report', <Link key="r" className="font-medium underline underline-offset-4" href={`/reports/${v.report.id}?edition=${k.edition}`}>{v.report.name}, {fmtDay(v.report.on)}, edition {k.edition}</Link>], ['Belongs to', fmtDate(k.effective_on)], ['Why', k.reason], ['Proof', v.document ? <Link key="d" className="font-medium underline underline-offset-4" href={`/documents/${v.document.id}`}>{v.document.title}</Link> : null], ['Reported', `${fmtDateTime(k.raised_at)} by ${k.raised_by_name}`], k.state === 'open' && k.due_at ? ['Decide by', fmtDateTime(k.due_at)] : null]} />
      </Section>
      {k.decided_at ? <Section title="Decision"><Facts items={[['Decided', `${fmtDateTime(k.decided_at)} by ${k.decided_by_name}`], ['Finding', k.decision_note], ['Source', k.source_ref], k.state === 'accepted' ? ['Report now', <Link key="n" className="font-medium underline underline-offset-4" href={`/reports/${v.report.id}`}>Edition {v.report.edition}</Link>] : null]} /></Section> : null}
    </>
  );
}
