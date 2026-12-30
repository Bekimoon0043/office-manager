import type { Metadata } from 'next';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { FileDown, PenLine } from 'lucide-react';
import { getMe } from '@/lib/session';
import { roleText } from '@/lib/labels';
import { todayInCompanyTz } from '@/lib/format';
import { formDefinitions } from '@/lib/forms/definitions';
import { FIELD_HINT, LINE_NOTES, fieldLabel, filingNote, hasStarters } from '@/lib/forms/guide';
import practice from '@/lib/forms/practice.json';
import { LINK } from '@/components/engineering/shared';
import { TryForm, type Example } from '@/components/forms/try-form';
import { Letterhead } from '@/components/reports/letterhead';
import { PrintButton } from '@/components/stock/print-button';
import { sentence } from '@/components/stock/shared';
import { Button } from '@/components/ui/button';
import { Facts, NextStep, PageHeader, Section, Split } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Form template' };

/** The examples of the package. The second offer carries a wrong total on purpose. */
function examplesOf(id: string): Example[] {
  const own = (practice as unknown as Array<{ form: string; values: Record<string, string> }>).filter((r) => r.form === id);
  return own.map((r, i) => ({ name: own.length === 1 ? 'Fill in the example' : i === 0 ? 'Example that fits' : 'Example with a mistake', values: r.values }));
}

const HOW = {
  generic: 'Fill it in here. The platform sends it to the right reviewers.', native: 'This work has its own screen, which asks for the same answers.',
  system: 'The platform writes this record from the work itself. Nobody types it in.', disabled: 'This form belongs to an optional function that is not switched on.',
};

export default async function TemplatePage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!/^[A-Z]{1,2}\d{2}$/.test(id)) notFound();
  await getMe();
  const [d] = await formDefinitions({ id });
  if (!d) notFound();
  const open = d.entry_mode === 'generic' ? `/forms/${id}` : d.entry_mode === 'native' ? d.native_path : hasStarters(id) ? `/growth/templates/${id}` : null;
  const th = 'w-[36%] border border-ink/35 bg-[#f4f6f4] px-2 text-left font-semibold', td = 'border border-ink/35 px-2';
  // rows get lower as they get more, so the longest form still stays on one page
  const high = d.fields.length > 12 ? 'h-7' : d.fields.length > 8 ? 'h-9' : 'h-11';
  const fixed = (rows: string[]) => <table className="mt-3 w-full border-collapse text-xs"><tbody>{rows.map((x) => <tr key={x}><th scope="row" className={`h-8 ${th}`}>{x}</th><td className={td} /></tr>)}</tbody></table>;
  return (
    <>
      <div className="print:hidden">
        <PageHeader
          back={{ href: '/registers?view=forms', label: 'All forms' }} kicker={`${d.code} · ${d.grp}`} title={d.title}
          actions={<><Button asChild variant="secondary"><a href={`/forms/word?id=${id}`}><FileDown aria-hidden="true" />Word file</a></Button><PrintButton /></>}
        >{d.control ? <p className="mt-2 max-w-3xl text-muted">{d.control}</p> : null}</PageHeader>
        <NextStep mine={d.entry_mode === 'generic'} idle={!open} label="How to use it" text={HOW[d.entry_mode]}>
          {open ? <Button asChild variant="primary"><Link href={open}><PenLine aria-hidden="true" />{d.entry_mode === 'generic' ? 'Fill it in' : d.entry_mode === 'native' ? 'Open the screen' : 'See the starting texts'}</Link></Button> : null}
        </NextStep>
        <Split sideLabel="About this form" side={
          <Section title="About this form">
            <Facts items={[
              ['Started by', sentence(roleText(d.initiator))], ['Review', sentence(roleText(d.review))],
              ['Filed under', d.filing_classes ? <span key="f"><span className="num">{d.filing_classes.short_code}</span> {d.filing_classes.label}{filingNote(id) ? <span className="mt-1 block text-muted">{filingNote(id)}</span> : null}</span> : filingNote(id)],
              ['Register', d.registers ? <Link key="r" className={LINK} href={`/registers/${d.registers.code}`}>{d.registers.name}</Link> : null],
              ['Lines', LINE_NOTES[id] ?? null],
              ['Before sending', d.checks.length ? <ul key="c" className="list-disc space-y-1 pl-4">{d.checks.map((c) => <li key={c}>{c}</li>)}</ul> : null],
            ]} />
          </Section>
        }>
          <Section title="What it asks for" count={d.fields.length}>
            <ol className="grid sm:grid-cols-2">
              {d.fields.map((f, i) => (
                <li key={f.key} className="flex gap-3 border-b border-rule px-4 py-2.5 text-sm sm:px-5">
                  <span aria-hidden="true" className="num w-5 shrink-0 text-right text-muted">{i + 1}</span>
                  <span className="min-w-0"><span className="font-semibold">{fieldLabel(f.label)}</span> {f.required ? null : <span className="text-muted">(if it applies)</span>}
                    <span className="block text-muted">{f.type === 'choice' && f.choices?.length ? f.choices.join(', ') : FIELD_HINT[f.type] ?? (f.type === 'memo' ? 'a few sentences' : 'short text')}</span></span>
                </li>
              ))}
            </ol>
          </Section>
          <Section title="Practise with it"><TryForm id={id} fields={d.fields} examples={examplesOf(id)} /></Section>
        </Split>
      </div>

      <article className="hidden print:block">
        <Letterhead on={todayInCompanyTz()} about={d.code} />
        <p className="text-xs font-semibold text-[#87642c]">{d.grp}</p>
        <h1 className="text-xl font-semibold">{d.title}</h1>
        <p className="mt-1 text-xs">Started by {roleText(d.initiator)}. Review: {roleText(d.review)}.{d.filing_classes ? ` Filed under ${d.filing_classes.short_code} ${d.filing_classes.label}.` : ''}</p>
        {d.control ? <p className="mt-1 text-sm">{d.control}</p> : null}
        {fixed(['Record ID * / Scope reference *', 'Owner * / Record date *', 'Evidence reference / Revision'])}
        <table className="mt-3 w-full border-collapse text-xs"><tbody>{d.fields.map((f) => (
          <tr key={f.key}><th scope="row" className={`${high} ${th}`}>{fieldLabel(f.label)}{f.required ? ' *' : ''}{FIELD_HINT[f.type] ? <span className="font-normal"> ({FIELD_HINT[f.type]})</span> : null}</th><td className={td}>{f.type === 'choice' ? f.choices?.map((c) => <span key={c} className="mr-5 inline-block">&#9744; {c}</span>) : null}</td></tr>
        ))}</tbody></table>
        {fixed(['Next owner / Follow-up time', 'Notes or missing evidence', 'Decision receipt / Reviewer / Date'])}
        <p className="mt-2 text-[0.6875rem]">* needed to complete the form. Blank form only. Decisions are recorded in the platform. Repeat line records under the same parent reference.</p>
      </article>
    </>
  );
}
