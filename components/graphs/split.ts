import { stateLabel, stateOrder } from '@/lib/labels';
import type { Ink, Part } from '@/components/graphs/donut';

const TONES: Record<string, Ink> = { ok: 'ok', warn: 'warn', danger: 'danger', info: 'info', gold: 'chart-3', neutral: 'chart-rest' };
/** For a second state of the same tone: a colour that no other part looks like. */
const SPARE: Array<[Ink, Ink[]]> = [['chart-4', []], ['chart-3', ['warn']], ['chart-2', ['info']], ['chart-1', ['ok']], ['chart-rest', []]];

/** Records by their state, in the order the work moves through them and in the colour of its badge. After four states the rest is one part. */
export function byState(kind: Parameters<typeof stateLabel>[0], states: string[]): Part[] {
  const labels = states.map((s) => stateLabel(kind, s).label), n = (l: string) => labels.filter((x) => x === l).length;
  const order = stateOrder(kind), seen = [...new Set(labels)].sort((a, b) => order.indexOf(a) - order.indexOf(b));
  const head = seen.length <= 5 ? seen : seen.slice(0, 4), rest = seen.slice(head.length).reduce((t, l) => t + n(l), 0);
  const used: Ink[] = [];
  const inks = head.map((label) => { const ink = TONES[stateLabel(kind, states[labels.indexOf(label)]).tone] ?? 'chart-rest'; if (used.includes(ink)) return null; used.push(ink); return ink; });
  const spare = () => { const [ink] = SPARE.find(([x, like]) => ![x, ...like].some((y) => used.includes(y))) ?? ['chart-rest' as const]; used.push(ink); return ink; };
  return [...head.map((label, i) => ({ label, value: n(label), ink: inks[i] ?? spare() })), ...(rest ? [{ label: 'Other', value: rest, ink: 'chart-rest' as const }] : [])];
}

/** How often each word occurs, the most frequent first. */
export function tally(words: Array<string | null | undefined>, keep = 6): Array<{ label: string; value: number }> {
  const n = new Map<string, number>();
  for (const w of words) if (w) n.set(w, (n.get(w) ?? 0) + 1);
  return [...n].map(([label, value]) => ({ label, value })).sort((a, b) => b.value - a.value || a.label.localeCompare(b.label)).slice(0, keep);
}
