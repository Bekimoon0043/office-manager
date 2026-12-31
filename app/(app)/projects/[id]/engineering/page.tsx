import type { Metadata } from 'next';
import { notFound } from 'next/navigation';
import { projectChoices } from '@/lib/data';
import { read } from '@/lib/core/queries';
import type { EngineeringFile } from '@/lib/engineering';
import { Notice, PageHeader, StateBadge, Tabs } from '@/components/ui/display';
import { ProjectLink } from '@/components/project-link';
import { BasisView } from '@/components/engineering/basis';
import { HandoverView } from '@/components/engineering/handover';
import { MaterialsView } from '@/components/engineering/materials';
import { ProgrammeView } from '@/components/engineering/programme';
import { QualityView } from '@/components/engineering/quality';
import { ReportDefect } from '@/components/engineering/shared';
import { ReadyView, WorkView } from '@/components/engineering/work';

export const metadata: Metadata = { title: 'Technical and quality' };

const VIEWS = [['ready', 'Ready now'], ['basis', 'Basis'], ['materials', 'Materials'], ['programme', 'Programme'], ['work', 'Installation'], ['quality', 'Quality'], ['handover', 'Handover']] as const;

export default async function EngineeringPage({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ view?: string }> }) {
  const { id } = await params;
  const wanted = (await searchParams).view;
  const view = VIEWS.find(([k]) => k === wanted)?.[0] ?? 'ready';
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const [e, choices] = await Promise.all([read<EngineeringFile | null>('get_engineering', { p_project: id, p_view: view }), projectChoices(id)]);
  if (!e) notFound();
  const c = e.counts;
  const count: Record<string, number | undefined> = { basis: c.basis + c.impacts, materials: c.materials, programme: c.progress, work: c.work, quality: c.quality };
  return (
    <>
      <div>
        <PageHeader kicker={<ProjectLink project={e.project} />} title="Technical and quality" actions={<><StateBadge kind="project" state={e.project.stage} />{view === 'ready' ? <ReportDefect projectId={id} choices={choices} size="sm" /> : null}</>} />
        {e.project.is_paused ? <Notice tone="danger" title="This project is paused">Work waits until management resumes it.</Notice> : null}
      </div>
      <Tabs current={view} tabs={VIEWS.map(([key, label]) => ({ key, label, href: `/projects/${id}/engineering${key === 'ready' ? '' : `?view=${key}`}`, count: count[key] || undefined }))} />
      {view === 'ready' ? <ReadyView e={e} /> : view === 'basis' ? <BasisView e={e} choices={choices} /> : view === 'materials' ? <MaterialsView e={e} choices={choices} /> : view === 'programme' ? <ProgrammeView e={e} choices={choices} />
        : view === 'work' ? <WorkView e={e} choices={choices} /> : view === 'quality' ? <QualityView e={e} choices={choices} /> : <HandoverView e={e} choices={choices} />}
    </>
  );
}
