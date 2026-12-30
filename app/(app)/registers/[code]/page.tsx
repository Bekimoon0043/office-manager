import { roleText } from '@/lib/labels';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { getMe } from '@/lib/session';
import { peopleNames } from '@/lib/data';
import { createClient } from '@/lib/supabase/server';
import { fmtDate } from '@/lib/format';
import { Button } from '@/components/ui/button';
import { Empty, Facts, PageHeader, RowLink, Section, Split, StateBadge } from '@/components/ui/display';

export const metadata = { title: 'Register' };

export default async function RegisterPage({ params }: { params: Promise<{ code: string }> }) {
  const { code } = await params;
  if (!/^RG\d{2}$/.test(code)) notFound();
  await getMe();
  const supabase = await createClient();
  const { data: reg } = await supabase.from('registers').select('code, name, owner_role, additional_columns, guard, native_path').eq('code', code).maybeSingle();
  if (!reg) notFound();
  const { data: forms } = await supabase.from('form_definitions').select('id, title, entry_mode, native_path').eq('register_code', code).order('id');
  const ids = (forms ?? []).map((f) => f.id as string);
  const { data: records } = ids.length
    ? await supabase.from('form_records').select('id, ref, form_id, state, owner_id, project_id, recorded_on, follow_up_at, next_owner_id').in('form_id', ids).order('created_at', { ascending: false }).limit(200)
    : { data: [] };
  const names = await peopleNames();
  const title = new Map((forms ?? []).map((f) => [f.id as string, f.title as string]));
  const generic = (forms ?? []).filter((f) => f.entry_mode === 'generic');

  return (
    <>
      <div>
        <PageHeader back={{ href: '/registers', label: 'Registers and forms' }} kicker={reg.code} title={reg.name} actions={reg.native_path ? <Button asChild variant="secondary"><Link href={reg.native_path}>Open the working list</Link></Button> : undefined} />
      </div>
      <Split side={
        <Section title="Register">
          <Facts items={[['Kept by', roleText(reg.owner_role as string)], ['Guard', reg.guard], ['Extra columns', reg.additional_columns]]} />
        </Section>
      }>
        {generic.length ? (
          <Section title="Add an entry">
            <div className="flex flex-wrap gap-2 px-4 py-3">
              {generic.map((f) => <Button key={f.id as string} asChild size="sm" variant="secondary"><Link href={`/forms/${f.id}`}>{f.id} {f.title}</Link></Button>)}
            </div>
          </Section>
        ) : null}
        <Section title="Entries" count={records?.length ?? 0}>
          {(records ?? []).length === 0 ? (
            <Empty>{reg.native_path ? 'This register is kept by its own screen. No separate form entries are recorded.' : 'No entries you can read yet.'}</Empty>
          ) : (records ?? []).map((r) => (
            <RowLink
              key={r.id as string} href={`/records/${r.id}`} refText={r.ref as string} title={title.get(r.form_id as string) ?? (r.form_id as string)}
              meta={<><span>{names.get(r.owner_id as string) ?? 'Owner'}</span><span className="num">{fmtDate(r.recorded_on as string)}</span>{r.next_owner_id ? <span>Next: {names.get(r.next_owner_id as string)}{r.follow_up_at ? `, ${fmtDate(r.follow_up_at as string)}` : ''}</span> : null}</>}
              right={<StateBadge kind="record" state={r.state as string} />}
            />
          ))}
        </Section>
      </Split>
    </>
  );
}
