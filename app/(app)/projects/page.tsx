import Link from 'next/link';
import type { Metadata } from 'next';
import { getMe, read } from '@/lib/session';
import { peopleNames } from '@/lib/data';
import { createClient } from '@/lib/supabase/server';
import { ProjectCard, type CardFigures } from '@/components/projects/card';
import { Donut } from '@/components/graphs/donut';
import { ChartCard } from '@/components/graphs/parts';
import { Skyline } from '@/components/graphs/skyline';
import { stateLabel } from '@/lib/labels';
import { Empty, PageHeader, Section, Tabs } from '@/components/ui/display';
import { Button } from '@/components/ui/button';

export const metadata: Metadata = { title: 'Projects' };

const VIEWS = {
  ongoing: { label: 'Ongoing', stages: ['mobilizing', 'executing', 'testing', 'aftercare'] },
  potential: { label: 'Potential', stages: ['draft', 'intake', 'pursuit', 'submitted', 'awarded'] },
  exceptions: { label: 'Exceptions', stages: [] as string[] },
  history: { label: 'History', stages: ['closed', 'unsuccessful', 'terminated'] },
} as const;
type View = keyof typeof VIEWS;

type Row = {
  id: string; ref: string | null; name: string; stage: string; entry_route: string; is_paused: boolean; pm_id: string | null;
  creator_id: string; client_name: string | null; duplicate_state: string | null; pause_reason: string | null; updated_at: string; bid_deadline: string | null;
};

export default async function ProjectsPage({ searchParams }: { searchParams: Promise<{ view?: string }> }) {
  const sp = await searchParams;
  const view: View = sp.view && sp.view in VIEWS ? (sp.view as View) : 'ongoing';
  const me = await getMe();
  const supabase = await createClient();
  const names = await peopleNames();
  const { data, error } = await supabase
    .from('projects')
    .select('id, ref, name, stage, entry_route, is_paused, pm_id, creator_id, client_name, duplicate_state, pause_reason, updated_at, bid_deadline')
    .order('updated_at', { ascending: false })
    .limit(500);
  if (error) throw new Error(error.message);
  const all = (data ?? []) as Row[];
  const isException = (p: Row) => !['closed', 'unsuccessful'].includes(p.stage) && (p.is_paused || p.duplicate_state === 'review' || (p.stage !== 'draft' && p.stage !== 'intake' && p.stage !== 'terminated' && !p.pm_id));
  const inView = (p: Row, v: View) => (v === 'exceptions' ? isException(p) : (VIEWS[v].stages as readonly string[]).includes(p.stage));
  const rows = all.filter((p) => inView(p, view));
  // the same read the dashboard uses: progress, what is late or on hold, and whose move it is
  const figures = new Map(view === 'history' || !rows.length ? [] : (await read<{ projects: CardFigures[] }>('dashboard')).projects.map((x) => [x.id, x]));

  const towers = view === 'ongoing' ? rows.flatMap((p) => { const x = figures.get(p.id); return x?.progress?.status === 'ok' ? [{ id: p.id, name: p.name, ref: p.ref, done: Number(x.progress.accepted_pct ?? 0), plan: x.planned_pct, href: `/projects/${p.id}`, paused: p.is_paused }] : []; }).sort((a, b) => ((b.plan ?? b.done) - b.done) - ((a.plan ?? a.done) - a.done)) : [];
  const INKS = ['chart-1', 'chart-2', 'chart-3', 'chart-4', 'chart-rest'] as const;

  return (
    <>
      <PageHeader title="Projects" actions={<Button asChild variant="primary"><Link href="/projects/new">Propose project</Link></Button>} />
      <Tabs current={view} tabs={(Object.keys(VIEWS) as View[]).map((k) => ({ key: k, label: VIEWS[k].label, href: k === 'ongoing' ? '/projects' : `/projects?view=${k}`, count: all.filter((p) => inView(p, k)).length }))} />
      {rows.length === 0 ? (
        <Section title={VIEWS[view].label} count={0}>
          <Empty>
            {view === 'ongoing' ? 'No activated project is visible to you. A project appears here after management activates it.'
              : view === 'potential' ? 'No opportunities or pending projects are visible to you.'
                : view === 'exceptions' ? 'No project is paused, under duplicate review or without an owner.'
                  : 'No closed, unsuccessful or terminated projects yet.'}
          </Empty>
        </Section>
      ) : (
        <>
        {towers.length ? <ChartCard title="How far each project is" note="A building is full when all work is accepted. The gold line is the plan for today." className="mb-5"><Skyline towers={towers} /></ChartCard> : null}
        {view === 'potential' || view === 'history' ? <ChartCard title={view === 'history' ? 'How they ended' : 'Where the opportunities stand'} className="mb-5 max-w-xl"><Donut unit={['project', 'projects']} parts={VIEWS[view].stages.map((s, i) => ({ label: stateLabel('project', s).label, value: rows.filter((p) => p.stage === s).length, ink: INKS[i] }))} /></ChartCard> : null}
        <section aria-label={VIEWS[view].label} className="grid gap-4">
          {rows.map((p) => {
            const x = figures.get(p.id);
            return (
              <ProjectCard
                key={p.id} p={p} x={x} own={p.pm_id === me.person.id} turn={Boolean(x?.next_step?.holder_names?.includes(me.person.name))}
                who={p.pm_id ? `Owner: ${names.get(p.pm_id) ?? 'assigned'}` : p.stage === 'draft' || p.stage === 'intake' ? `Proposed by ${names.get(p.creator_id) ?? 'a colleague'}` : <span className="font-semibold text-danger">No owner</span>}
              />
            );
          })}
        </section>
        </>
      )}
    </>
  );
}
