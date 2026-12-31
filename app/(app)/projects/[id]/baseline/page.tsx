import { notFound } from 'next/navigation';
import { read } from '@/lib/core/queries';
import { Notice, PageHeader } from '@/components/ui/display';
import { BaselineForm, type BaselinePackage } from './baseline-form';

export const metadata = { title: 'Change baseline' };

type ProjectDetail = {
  project: { id: string; ref: string; name: string; version: number };
  packages: Array<BaselinePackage & { state: string }>;
  progress: { baseline_revision: number | null };
  can: { request_baseline_change: boolean };
};

export default async function BaselinePage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const data = await read<ProjectDetail | null>('get_project', { p_id: id });
  if (!data) notFound();
  const p = data.project;
  return (
    <div>
      <PageHeader back={{ href: `/projects/${p.id}`, label: `${p.ref} ${p.name}` }} title="Change baseline">
        <p className="mt-2 max-w-2xl text-sm text-muted">
          The approved plan stays as it is until management decides this change. Work already accepted is kept. The earlier baseline{data.progress.baseline_revision ? ` (revision ${data.progress.baseline_revision})` : ''} is preserved in the history.
        </p>
      </PageHeader>
      {data.can.request_baseline_change ? (
        <BaselineForm projectId={p.id} version={p.version} packages={data.packages.filter((w) => w.state !== 'cancelled')} />
      ) : (
        <Notice tone="info" title="A baseline change cannot be proposed now">
          Only the project owner can propose one, while the job is in execution or testing and no other baseline change is waiting for a decision.
        </Notice>
      )}
    </div>
  );
}
