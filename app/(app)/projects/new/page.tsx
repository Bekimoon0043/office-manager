import type { Metadata } from 'next';
import { getMe } from '@/lib/session';
import { createClient } from '@/lib/supabase/server';
import { PageHeader } from '@/components/ui/display';
import { ProjectForm, type ProjectDraft } from './project-form';

export const metadata: Metadata = { title: 'Propose project' };

export default async function NewProjectPage({ searchParams }: { searchParams: Promise<{ draft?: string }> }) {
  const sp = await searchParams;
  const me = await getMe();
  let draft: ProjectDraft | null = null;
  if (sp.draft) {
    const supabase = await createClient();
    const { data } = await supabase
      .from('projects')
      .select('id, version, name, entry_route, purpose, intended_result, lead_division_id, contributing_division_ids, delivery_profile, client_name, sponsor_id, site_location, source, external_contract_ref, next_required_date, urgency, deliverables, stage, creator_id')
      .eq('id', sp.draft)
      .maybeSingle();
    if (data && data.stage === 'draft' && data.creator_id === me.person.id) {
      const { data: c } = await supabase.from('project_commercials').select('currency, preliminary_value, likely_expenses').eq('project_id', data.id).maybeSingle();
      draft = { ...(data as Omit<ProjectDraft, 'currency' | 'preliminary_value' | 'likely_expenses'>), currency: c?.currency ?? null, preliminary_value: c?.preliminary_value ?? null, likely_expenses: c?.likely_expenses ?? null };
    }
  }
  return (
    <div>
      <PageHeader back={{ href: '/projects', label: 'Projects' }} title={draft ? 'Edit project intake' : 'Propose project'}>
        <p className="mt-2 max-w-2xl text-sm text-muted">
          Anyone can propose a project. Management decides whether it is pursued or activated, and names its owner. The project keeps one reference from this intake to its closure.
        </p>
      </PageHeader>
      <ProjectForm draft={draft} />
    </div>
  );
}
