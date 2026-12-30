import { read } from '@/lib/session';
import type { Explanation } from '@/lib/assist';
import { Action } from '@/components/action';
import { note } from '@/components/engineering/shared';
import { Section } from '@/components/ui/display';

/** Opened on request, so that a correction later reaches everybody who read it. The report itself never waits for it. */
export async function ReportExplanation({ reportId, edition }: { reportId: string; edition: number }) {
  const x = await read<Explanation | null>('report_explanation', { p_report: reportId, p_edition: edition });
  if (!x) return null;
  if (x.state === 'withheld') return null;
  if (x.state === 'withdrawn') return x.seen ? <Section title="Explanation" className="mb-5"><p className="px-4 py-3 text-sm">The explanation was withdrawn because it was wrong{x.reason ? `: ${x.reason}` : ''}. Use the figures of the report.</p></Section> : null;
  if (!x.texts) return <div className="mb-5"><Action label="Explain this report" operation="assist.show" base={{ explanation_id: x.id }} /></div>;
  return (
    <Section title="Explanation" className="mb-5" action={<Action label="This is wrong" size="sm" variant="quiet" operation="assist.wrong" base={{ explanation_id: x.id }} description="The text disappears for everybody, and all who read it are told. The report stays." fields={[note('What is wrong', true, 'reason')]} />}>
      <p className="border-b border-rule px-4 py-3">{x.texts.en}</p><p lang="am" className="px-4 py-3">{x.texts.am}</p>
      <p className="border-t border-rule px-4 py-2 text-xs text-muted">Written by a language model. The figures of the report decide.</p>
    </Section>
  );
}
