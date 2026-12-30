import type { Metadata } from 'next';
import { getMe } from '@/lib/session';
import { createClient } from '@/lib/supabase/server';
import { processOptions, projectOptions } from '@/lib/data';
import { PageHeader } from '@/components/ui/display';
import { DocumentForm } from './document-form';

export const metadata: Metadata = { title: 'Add record' };

export default async function NewDocumentPage({ searchParams }: { searchParams: Promise<{ project?: string; process?: string; class?: string }> }) {
  const sp = await searchParams;
  await getMe();
  const supabase = await createClient();
  const [projects, processes, { data: classes }, { data: policy }] = await Promise.all([
    projectOptions(),
    processOptions(),
    supabase.from('filing_classes').select('code, short_code, label, contents, scope_kind, access_class').order('code'),
    supabase.from('policy_settings').select('value').eq('key', 'documents.max_upload_mb').maybeSingle(),
  ]);
  return (
    <div>
      <PageHeader title="Add record" back={{ href: '/documents', label: 'Documents' }}>
        <p className="mt-2 max-w-2xl text-sm text-muted">
          Every file is stored once, gets a permanent reference and is never overwritten. A corrected file becomes a new revision of the same record.
        </p>
      </PageHeader>
      <DocumentForm
        projects={projects}
        processes={processes}
        classes={(classes ?? []).map((c) => ({ code: c.code as string, label: `${c.short_code} · ${c.label}`, contents: c.contents as string | null, scope: c.scope_kind as string, access: c.access_class as string }))}
        initialProject={sp.project ?? ''}
        initialProcess={sp.process ?? ''}
        initialClass={sp.class ?? ''}
        maxMb={Number(policy?.value ?? 50) || 50}
      />
    </div>
  );
}
