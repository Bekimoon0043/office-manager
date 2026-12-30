import type { Metadata } from 'next';
import { getMe } from '@/lib/session';
import { EventForm, WaitingEvents } from '@/components/contracts/capture';
import { choices } from '@/components/contracts/shared';
import { isId } from '@/components/stock/shared';
import { Notice, PageHeader } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Record an instruction or delay' };

export default async function NewEventPage({ searchParams }: { searchParams: Promise<{ project?: string }> }) {
  const [sp, me, projects] = await Promise.all([searchParams, getMe(), choices('projects')]);
  const project = sp.project && isId(sp.project) && projects.some((p) => p.value === sp.project) ? sp.project : projects.length === 1 ? projects[0].value : '';
  return (
    <div className="max-w-3xl">
      <PageHeader back={{ href: '/contracts', label: 'Contracts' }} title="Record an instruction or delay" />
      <WaitingEvents me={me.person.id} />
      {projects.length ? <EventForm me={me.person.id} projects={projects} project={project} /> : <Notice title="You are not on a running project">Ask the project owner to record it, or to add you to the project.</Notice>}
    </div>
  );
}
