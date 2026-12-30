import Link from 'next/link';
import { fmtDate, fmtNumber } from '@/lib/format';
import { stateLabel } from '@/lib/labels';
import { cn } from '@/lib/utils';
import { PlanBar } from '@/components/charts';
import { LinkPending } from '@/components/link-pending';
import { Badge, StateBadge } from '@/components/ui/display';
import { routeOf } from '@/components/projects/stages';

export type CardProject = { id: string; ref: string | null; name: string; stage: string; entry_route: string; is_paused: boolean; client_name: string | null; duplicate_state: string | null; pause_reason: string | null; bid_deadline: string | null };
/** the figures the dashboard read gives for a project in work */
export type CardFigures = {
  id: string; progress: { status: string; accepted_pct?: number; reason?: string } | null; planned_pct: number | null; next_step: { text: string | null; holder_names: string | null } | null;
  overdue_tasks: number; blocked_tasks: number; pending_decisions: number; report_status: string | null;
};

/** A project at a glance: where it stands, how far it is, what is wrong and whose move it is. */
export function ProjectCard({ p, x, who, own, turn }: { p: CardProject; x?: CardFigures; who: React.ReactNode; own: boolean; turn: boolean }) {
  const ok = x?.progress?.status === 'ok';
  const accepted = Number(x?.progress?.accepted_pct ?? 0), planned = x?.planned_pct ?? null;
  const gap = ok && planned !== null ? Math.round((planned - accepted) * 10) / 10 : null;
  const route = routeOf(p.entry_route), at = route.indexOf(p.stage);
  const next = x?.next_step?.text?.replace(/ \([A-Z]\d+\)/g, '');
  return (
    <Link href={`/projects/${p.id}`} className={cn('tap card card-lift enter relative grid gap-x-8 gap-y-4 overflow-hidden rounded-lg px-4 py-4 sm:px-6 sm:py-5 md:grid-cols-[minmax(0,1fr)_17rem]', (own || turn) && 'before:absolute before:inset-y-0 before:left-0 before:w-1 before:bg-gold')}>
      <span className="block min-w-0">
        <span className="num block text-xs text-muted">{p.ref ?? 'Not yet registered'}</span>
        <span className="mt-0.5 block text-lg leading-snug font-semibold tracking-[-0.012em] break-words">{p.name}</span>
        <span className="mt-0.5 flex flex-wrap gap-x-3 text-sm text-muted">
          {p.client_name ? <span>{p.client_name}</span> : p.entry_route === 'internal' ? <span>Internal initiative</span> : null}
          <span>{who}</span>
        </span>
        <span className="mt-2.5 flex flex-wrap gap-1.5">
          <StateBadge kind="project" state={p.stage} />
          {p.is_paused ? <Badge tone="danger">Paused</Badge> : null}
          {p.duplicate_state === 'review' ? <Badge tone="warn">Possible duplicate</Badge> : null}
          {x?.report_status === 'update_missing' ? <Badge tone="danger">Site update missing</Badge> : null}
          {x?.overdue_tasks ? <Badge tone="danger">{x.overdue_tasks} overdue</Badge> : null}
          {x?.blocked_tasks ? <Badge tone="warn">{x.blocked_tasks} on hold</Badge> : null}
          {x?.pending_decisions ? <Badge tone="gold">{x.pending_decisions} {x.pending_decisions === 1 ? 'decision' : 'decisions'} waiting</Badge> : null}
        </span>
        {p.is_paused && p.pause_reason ? <span className="mt-2 block text-sm">{p.pause_reason}</span>
          : next ? <span className="mt-2.5 block text-sm"><span className={turn ? 'font-semibold text-gold-ink' : 'text-muted'}>{turn ? 'Your next step: ' : 'Next: '}</span>{next}{!turn && x?.next_step?.holder_names ? <span className="text-muted"> With {x.next_step.holder_names}.</span> : null}</span> : null}
      </span>
      <span className="flex flex-col justify-center gap-3 text-sm">
        {ok ? (
          <span className="block">
            <span className="mb-2 flex items-end justify-between gap-3">
              <span className="num text-[1.75rem] leading-none font-semibold tracking-tight">{fmtNumber(accepted, 1)}%<span className="ml-1.5 text-sm font-normal tracking-normal text-muted">accepted</span></span>
              {gap !== null ? <span className={cn('num font-semibold', gap > 0 ? 'text-danger' : 'text-ok')}>{gap === 0 ? 'On plan' : `${fmtNumber(Math.abs(gap), 1)} points ${gap > 0 ? 'behind' : 'ahead'}`}</span> : null}
            </span>
            <PlanBar accepted={accepted} planned={planned} />
            <span className="num mt-2 block text-muted">{planned !== null ? `${fmtNumber(planned, 1)}% planned` : 'No planned dates'}</span>
          </span>
        ) : x?.progress ? <span className="font-semibold text-warn">Progress basis missing: {x.progress.reason}</span> : null}
        {p.bid_deadline && p.stage === 'pursuit' ? <span className="block"><span className="block text-muted">Bid due</span><span className="num block text-xl font-semibold tracking-tight">{fmtDate(p.bid_deadline)}</span></span> : null}
        {at >= 0 ? (
          <span className="block">
            <span aria-hidden="true" className="flex gap-1">{route.map((s, i) => <span key={s} className={cn('h-1 flex-1 rounded-full', i < at ? 'bg-brand' : i === at ? 'bg-gold' : 'bg-sunken')} />)}</span>
            <span className="num mt-1.5 block text-xs text-muted">Stage {at + 1} of {route.length}{route[at + 1] ? `, next ${stateLabel('project', route[at + 1]).label.split(',')[0]}` : ''}</span>
          </span>
        ) : null}
      </span>
      <LinkPending />
    </Link>
  );
}
