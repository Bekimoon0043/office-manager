import { Donut } from '@/components/graphs/donut';
import { ChartCard } from '@/components/graphs/parts';
import { byState } from '@/components/graphs/split';

/** Records by their state as a pie. With one or two states the list below says it faster, so nothing is drawn. */
export function StateChart({ title, kind, states, unit }: { title: string; kind: Parameters<typeof byState>[0]; states: string[]; unit: [string, string] }) {
  const parts = byState(kind, states);
  return parts.length < 3 ? null : <ChartCard title={title} className="mb-5 max-w-xl"><Donut unit={unit} parts={parts} /></ChartCard>;
}
