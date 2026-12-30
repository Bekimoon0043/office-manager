import type { Metadata } from 'next';
import { getMe } from '@/lib/session';
import { createClient } from '@/lib/supabase/server';
import { roleText } from '@/lib/labels';
import { fieldLabel } from '@/lib/forms/guide';
import { Bars, ChartCard } from '@/components/graphs/parts';
import { FormLibrary, type LibraryForm } from '@/components/forms/library';
import { Empty, PageHeader, Row, RowLink, Section, Tabs } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Registers and forms' };

type FormDef = { id: string; title: string; grp: string; entry_mode: string; native_path: string | null; register_code: string | null; fields: Array<{ label: string }> };
type Filing = { code: string; short_code: string; label: string; contents: string | null; coordinating_role: string | null; scope_kind: string };
const SCOPES: Record<string, string> = { proposal: 'Proposals', active: 'Active projects', company: 'Company' };

export default async function RegistersPage({ searchParams }: { searchParams: Promise<{ view?: string; q?: string }> }) {
  const sp = await searchParams;
  const view = sp.view === 'forms' || sp.view === 'filing' ? sp.view : 'registers';
  await getMe();
  const supabase = await createClient();
  const [{ data: registers }, { data: forms }, { data: records }, { data: filing }] = await Promise.all([
    supabase.from('registers').select('code, name, owner_role, guard, native_path').order('code'),
    supabase.from('form_definitions').select('id, title, grp, entry_mode, native_path, register_code, fields').order('id'),
    supabase.from('form_records').select('id, form_id, state').neq('state', 'void').limit(5000),
    supabase.from('filing_classes').select('code, short_code, label, contents, coordinating_role, scope_kind').order('code'),
  ]);
  const defs = (forms ?? []) as FormDef[], classes = (filing ?? []) as Filing[];
  const byForm = new Map<string, number>(), byRegister = new Map<string, number>();
  const formRegister = new Map(defs.map((f) => [f.id, f.register_code]));
  for (const r of records ?? []) {
    const id = r.form_id as string, reg = formRegister.get(id);
    byForm.set(id, (byForm.get(id) ?? 0) + 1);
    if (reg) byRegister.set(reg, (byRegister.get(reg) ?? 0) + 1);
  }
  const library = defs.map((f): LibraryForm => ({ id: f.id, title: f.title, grp: f.grp, mode: f.entry_mode, open: f.entry_mode === 'generic' ? `/forms/${f.id}` : f.entry_mode === 'native' ? f.native_path : null, fields: f.fields.map((x) => fieldLabel(x.label)), used: byForm.get(f.id) ?? 0 }));
  const filled = (registers ?? []).map((r) => ({ label: r.name as string, value: byRegister.get(r.code as string) ?? 0, href: `/registers/${r.code}` })).filter((x) => x.value).sort((a, b) => b.value - a.value);
  const scopes = [...new Set(classes.map((c) => c.scope_kind))];

  return (
    <>
      <PageHeader title="Registers and forms">
        <p className="mt-2 max-w-2xl text-sm text-muted">
          {view === 'forms' ? 'Every form of the company. Fill it in here, print a blank one or take it in Word.' : view === 'filing' ? 'Where each kind of file belongs. Choose the class when you file a document.' : 'The company registers. Each one lists the records of its forms.'}
        </p>
      </PageHeader>
      <Tabs current={view} tabs={[{ key: 'registers', label: 'Registers', href: '/registers', count: registers?.length }, { key: 'forms', label: 'Forms', href: '/registers?view=forms', count: defs.length }, { key: 'filing', label: 'Filing', href: '/registers?view=filing', count: classes.length }]} />
      {view === 'forms' ? <FormLibrary forms={library} start={(sp.q ?? '').trim().slice(0, 60)} />
        : view === 'filing' ? scopes.map((s) => {
          const own = classes.filter((c) => c.scope_kind === s);
          return (
            <Section key={s} title={SCOPES[s] ?? s} count={own.length} className="mb-5">
              <ul className="grid md:grid-cols-2">{own.map((c) => (
                <Row as="li" key={c.code}><p className="flex gap-3"><span className="num w-9 shrink-0 font-semibold text-brand">{c.short_code}</span><span className="min-w-0"><span className="font-semibold">{c.label}</span><span className="block text-muted">{c.contents}</span>{c.coordinating_role ? <span className="block text-xs text-muted">Kept by {roleText(c.coordinating_role)}</span> : null}</span></p></Row>
              ))}</ul>
            </Section>
          );
        })
          : <>
            {filled.length > 1 ? <ChartCard title="Where records were entered" note="Entries by register" className="mb-5"><Bars items={filled} unit={['entry', 'entries']} /></ChartCard> : null}
            <Section>
              {(registers ?? []).length === 0 ? <Empty>No registers are loaded.</Empty> : (registers ?? []).map((r) => (
                <RowLink
                  key={r.code as string} href={`/registers/${r.code}`} refText={r.code as string} title={r.name as string}
                  meta={<><span>Kept by {roleText(r.owner_role as string)}</span>{r.guard ? <span>{r.guard}</span> : null}</>}
                  right={<span className="num">{byRegister.get(r.code as string) ?? 0} form record{(byRegister.get(r.code as string) ?? 0) === 1 ? '' : 's'}</span>}
                />
              ))}
            </Section>
          </>}
    </>
  );
}
