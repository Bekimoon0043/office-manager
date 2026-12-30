import Link from 'next/link';
import { BookOpen } from 'lucide-react';
import { roleText } from '@/lib/labels';
import { notFound, redirect } from 'next/navigation';
import { getMe } from '@/lib/session';
import { createClient } from '@/lib/supabase/server';
import { processOptions, projectOptions } from '@/lib/data';
import { Button } from '@/components/ui/button';
import { Notice, PageHeader } from '@/components/ui/display';
import { RecordForm, type FormDefinition, type RecordDraft } from './record-form';

export const metadata = { title: 'Form' };

export default async function FormPage({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ record?: string; project?: string }> }) {
  const { id } = await params;
  const sp = await searchParams;
  if (!/^[A-Z]{1,2}\d{2}$/.test(id)) notFound();
  const me = await getMe();
  const supabase = await createClient();
  const { data: def } = await supabase.from('form_definitions').select('*').eq('id', id).maybeSingle();
  if (!def) notFound();
  if (def.entry_mode === 'native' && def.native_path) redirect(def.native_path);

  let draft: RecordDraft | null = null;
  if (sp.record) {
    const { data: rec } = await supabase.from('form_records').select('id, version, state, created_by, project_id, process_id, data, evidence, notes, next_owner_id, follow_up_at, recorded_on').eq('id', sp.record).eq('form_id', id).maybeSingle();
    if (rec && rec.created_by === me.person.id && ['draft', 'returned'].includes(rec.state as string)) draft = rec as RecordDraft;
  }
  const [projects, processes, { data: docs }] = await Promise.all([
    projectOptions(),
    processOptions(),
    supabase.from('documents').select('id, ref, title, project_id, process_id, current_revision_id').eq('status', 'active').not('current_revision_id', 'is', null).order('created_at', { ascending: false }).limit(300),
  ]);

  return (
    <div>
      <PageHeader back={{ href: '/registers?view=forms', label: 'Forms' }} kicker={`${def.code} · ${def.grp}`} title={def.title} actions={<Button asChild variant="secondary"><Link href={`/forms/${id}/template`}><BookOpen aria-hidden="true" />Blank form and example</Link></Button>}>
        <p className="mt-2 max-w-2xl text-sm text-muted">Started by {roleText(def.initiator)}. Review: {roleText(def.review)}.{def.control ? ` ${def.control}` : ''}</p>
      </PageHeader>
      {def.entry_mode === 'system' ? (
        <Notice tone="info" title="Recorded by the platform">This record is produced automatically from the work itself. It is not typed in by hand.</Notice>
      ) : def.entry_mode === 'disabled' ? (
        <Notice tone="info" title="Optional form, not enabled">This form belongs to an optional extension that Luxurycon has not switched on.</Notice>
      ) : (
        <RecordForm
          definition={def as FormDefinition}
          draft={draft}
          projects={projects}
          processes={processes}
          documents={(docs ?? []).map((d) => ({ value: `${d.id}|${d.current_revision_id}`, label: `${d.ref} · ${d.title}`, project_id: d.project_id as string | null, process_id: d.process_id as string | null }))}
          initialProject={sp.project ?? ''}
        />
      )}
    </div>
  );
}
