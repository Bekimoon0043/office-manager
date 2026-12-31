import type { Metadata } from 'next';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { todayInCompanyTz } from '@/lib/format';
import { read } from '@/lib/core/queries';
import type { GrowthFlags } from '@/components/nav';
import type { Starter } from '@/components/action';
import { kitOf } from '@/lib/growth/templates';
import { LINK } from '@/components/engineering/shared';
import { Fold } from '@/components/contracts/shared';
import { Letterhead } from '@/components/reports/letterhead';
import { PrintButton } from '@/components/stock/print-button';
import { Badge, Facts, NextStep, PageHeader, Section, Split } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Form and templates' };

const NAMES: Record<string, string> = {
  problem: 'Problem', cases: 'Real cases', effort: 'Effort today', gain: 'Expected gain', evidence: 'How it is measured', workflows: 'It touches', stop_rule: 'It stops when', route_reason: 'Why this way', reason: 'Reason', note: 'Note', evaluation: 'Comparison', restrictions: 'Limits', basis: 'Basis', environment: 'Works on', components: 'Parts', tests: 'Tests', limitations: 'Limits', rollback_note: 'Way back',
  audience: 'For whom', changes: 'What changes', test_data: 'Test data', upgrade: 'More seats', cancellation: 'Ending', support: 'Support', proposal: 'Proposal', title: 'Title', impact: 'Impact', workaround: 'What to do now', channel: 'Channel', summary: 'Summary', body: 'Answer', criteria: 'Who may enter', fees: 'Fees', disputes: 'Disputes', condition: 'Condition', uncertain: 'Not known', inspection: 'Viewing', eligibility: 'Who may offer',
  terms: 'Terms', request: 'Request', services: 'Services affected', defects: 'Defects', keys: 'Keys', equipment: 'Equipment', manuals: 'Manuals', required: 'What is handed over', outcome: 'Outcome', method: 'Method', rule: 'Rule', sample: 'How many', failure: 'If it fails', unit: 'Unit',
};
const CODED = new Set(['kind', 'origin', 'route', 'result', 'decision', 'direction', 'tie_rule', 'second_rule', 'withdrawal', 'reentry', 'paid', 'major', 'hold_point']);
/** The words in brackets stand out, because each must be replaced. */
const marked = (s: string) => s.split(/(\[[^\]]+\])/).map((x, i) => (x.startsWith('[') ? <mark key={i} className="rounded-[3px] bg-gold-soft text-gold-ink">{x}</mark> : x));

function Text({ s }: { s: Starter }) {
  const items = Object.entries(s.values).filter(([k, v]) => !CODED.has(k) && !(k === 'basis' && typeof v === 'string' && !v.includes(' ')) && !(k === 'outcome' && typeof v === 'string' && !v.includes(' ')));
  return <Facts items={items.map(([k, v]) => [NAMES[k] ?? 'Lines', Array.isArray(v) ? <ol key={k} className="list-decimal pl-4">{v.map((x, i) => <li key={i}>{typeof x === 'string' ? marked(x) : <><strong>{x.title}</strong>{Object.entries(x).filter(([c, y]) => c !== 'title' && !CODED.has(c) && c !== 'basis' && y).map(([c, y]) => <span key={c} className="block text-muted">{NAMES[c] ?? c}: {marked(y)}</span>)}</>}</li>)}</ol> : <span key={k} className="whitespace-pre-line">{marked(String(v))}</span>])} />;
}

export default async function TemplatePage({ params }: { params: Promise<{ form: string }> }) {
  const { form } = await params, k = kitOf(form);
  if (!k) notFound();
  const flags = await read<GrowthFlags>('growth_mine'), area = k.open.href.split(/[/?]/)[1] as keyof GrowthFlags, on = area === 'growth' || flags[area];
  const blank: Array<[string, string]> = [['Record ID', 'Required'], ['Scope reference', 'Required'], ['Owner', 'Required'], ['Record date', 'Required'], ...k.entries.map(([label, , need]): [string, string] => [label, need ? 'Required' : 'If it applies']), ['Evidence reference', 'If it applies'], ['Revision', 'If it applies']];
  return (
    <>
      <div className="print:hidden">
        <PageHeader back={{ href: '/growth/templates', label: 'Forms and templates' }} kicker={<span className="num">{k.id}</span>} title={k.title} state={<Badge>Optional</Badge>} actions={<PrintButton />}><p className="max-w-3xl text-sm text-muted">{k.purpose}</p></PageHeader>
        <NextStep idle={!on} mine={on} text={on ? k.open.how : 'This function is off. Ask for a trial before the form can be used.'}><Link className={LINK} href={on ? k.open.href : '/growth'}>{on ? k.open.label : 'See the optional functions'}</Link></NextStep>
        <Split sideLabel="About this form" side={<Section title="About this form"><Facts items={[['Prepared by', k.maker], ['Decided by', k.decider], ['Rule', k.rule], ['Filed under', k.filing]]} /></Section>}>
          <Section title="What it asks for"><Facts items={k.entries.map(([label, hint, need]) => [label, <span key={label}>{hint}{need ? '' : <span className="text-muted"> (if it applies)</span>}</span>])} /></Section>
          <div>{k.sets.map((set) => <Fold key={set.key} title={set.title} count={set.starters.length} open={k.sets.length < 4}>{set.starters.map((s) => <section key={s.name} className="border-t border-rule py-2"><h3 className="px-4 pt-1 font-semibold sm:px-5">{s.name}</h3><Text s={s} /></section>)}</Fold>)}</div>
        </Split>
      </div>
      <article className="hidden print:block">
        <Letterhead on={todayInCompanyTz()} about={`${k.id} · Optional form`} />
        <h1 className="text-xl font-semibold">{k.title}</h1><p className="mt-1 text-sm">{k.rule}</p>
        <table className="mt-4 w-full border-collapse text-sm"><tbody>{blank.map(([label, need]) => <tr key={label}><th scope="row" className="w-1/3 border border-ink/40 px-2 py-2 text-left align-top font-semibold">{label}<span className="block text-xs font-normal">{need}</span></th><td className="border border-ink/40 px-2 py-2">&nbsp;</td></tr>)}</tbody></table>
        <table className="mt-4 w-full border-collapse text-sm"><tbody>{['Next owner and time', 'Notes or outstanding evidence', 'Decision receipt', 'Reviewer and date'].map((x) => <tr key={x}><th scope="row" className="w-1/3 border border-ink/40 px-2 py-2 text-left font-semibold">{x}</th><td className="border border-ink/40 px-2 py-2">&nbsp;</td></tr>)}</tbody></table>
        <p className="mt-3 text-xs">Template only. Record decisions through the authorized workflow. Prepared by: {k.maker}. Decided by: {k.decider}. Filed under {k.filing}.</p>
      </article>
    </>
  );
}
