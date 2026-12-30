import { read } from '@/lib/session';
import { Badge, Row, Section } from '@/components/ui/display';

type Checks = { paused: boolean; rows: Array<{ state: 'ok' | 'note' | 'differs' | 'gap'; offer: string; text: string }> };
const WORD = { ok: ['Fits', 'ok'], note: ['Note', 'neutral'], differs: ['Differs', 'warn'], gap: ['Missing', 'warn'] } as const;

/** What differs between the offers. It chooses nobody and lifts no rule. */
export async function OfferChecks({ roundId }: { roundId: string }) {
  const c = await read<Checks | null>('offer_checks', { p_round: roundId });
  if (!c) return null;
  return <Section title="Compared by the platform" count={c.rows.length} className="mb-5">{c.paused ? <Row><p>The automatic comparison is paused. Compare the offers yourself.</p></Row> : c.rows.map((x, i) => (
    <Row key={i} className="flex gap-3"><span className="w-16 shrink-0"><Badge tone={WORD[x.state][1]}>{WORD[x.state][0]}</Badge></span><p className="min-w-0 break-words"><span className="font-semibold">{x.offer}.</span> {x.text}</p></Row>))}</Section>;
}
