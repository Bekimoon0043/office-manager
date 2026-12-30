import type { Metadata } from 'next';
import { getMe } from '@/lib/session';
import { processOptions, projectOptions } from '@/lib/data';
import { createClient } from '@/lib/supabase/server';
import { PageHeader } from '@/components/ui/display';
import { TaskForm, type TaskDraft } from './task-form';

export const metadata: Metadata = { title: 'New task' };

export default async function NewTaskPage({ searchParams }: { searchParams: Promise<{ draft?: string; project?: string; package?: string; linked?: string }> }) {
  const sp = await searchParams;
  const me = await getMe();
  const supabase = await createClient();
  const [projects, processes, packages] = await Promise.all([
    projectOptions(),
    processOptions(),
    supabase.from('work_packages').select('id, project_id, code, name, state').in('state', ['released']).order('code'),
  ]);
  let draft: TaskDraft | null = null;
  if (sp.draft) {
    const { data } = await supabase
      .from('tasks')
      .select('id, version, kind, title, intended_result, description, acceptance_checklist, project_id, process_id, work_package_id, receiving_division_id, priority, requested_date, request_reason, state, creator_id')
      .eq('id', sp.draft)
      .maybeSingle();
    if (data && data.state === 'draft' && data.creator_id === me.person.id) draft = data as TaskDraft;
  }
  return (
    <div className="max-w-3xl">
      <PageHeader back={{ href: '/tasks', label: 'Tasks' }} title={draft ? 'Edit draft' : 'New task'} />
      <TaskForm
        draft={draft}
        initial={{ project_id: sp.project ?? '', work_package_id: sp.package ?? '', linked_task_id: sp.linked ?? '' }}
        projects={projects.filter((p) => !['intake'].includes(p.stage)).map(({ value, label }) => ({ value, label }))}
        processes={processes}
        packages={(packages.data ?? []).map((w) => ({ value: w.id as string, label: `${w.code} ${w.name}`, project_id: w.project_id as string }))}
        mayAssignAnywhere={me.is_mgt}
      />
    </div>
  );
}
