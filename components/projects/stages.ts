import type { HistoryEvent } from '@/lib/types';
import { stateLabel } from '@/lib/labels';

const WORK = ['mobilizing', 'executing', 'testing', 'aftercare', 'closed'];
const ENDED = ['unsuccessful', 'terminated'];

/** The stages a project of this kind passes, in order. A signed contract or an internal initiative needs no offer. */
export const routeOf = (entryRoute: string) => entryRoute === 'potential' ? ['draft', 'intake', 'pursuit', 'submitted', 'awarded', ...WORK] : ['draft', 'intake', ...WORK];

export type Leg = { key: string; label: string; state: 'done' | 'current' | 'next' | 'skipped' | 'ended'; on: string | null };

const short = (stage: string) => stateLabel('project', stage).label.split(',')[0];

/**
 * Where a project stands on its way. The date is the day it entered the stage, from its own history.
 * A stage that was passed over is only said to be so when the history reaches back to the start.
 */
export function journey(entryRoute: string, stage: string, history: HistoryEvent[]): Leg[] {
  const moves = history.filter((h) => h.to && h.from !== h.to);
  const into = (s: string) => moves.find((h) => h.to === s) ?? null;
  const route = routeOf(entryRoute);
  const ended = ENDED.includes(stage);
  // a project that ended early stopped after the stage it left
  const at = ended ? route.indexOf(into(stage)?.from ?? 'intake') : route.indexOf(stage);
  const whole = Boolean(into('intake'));
  const legs = route.slice(0, ended ? at + 1 : undefined).map((key, i): Leg => {
    const entry = into(key);
    const before = ended ? i <= at : i < at;
    return {
      key, label: short(key), on: i <= at ? entry?.at ?? null : null,
      state: before ? (whole && key !== 'draft' && !entry ? 'skipped' : 'done') : i === at ? 'current' : 'next',
    };
  });
  return ended ? [...legs, { key: stage, label: short(stage), state: 'ended', on: into(stage)?.at ?? null }] : legs;
}
