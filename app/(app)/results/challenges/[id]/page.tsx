import Link from 'next/link';
import type { Metadata } from 'next';
import { notFound } from 'next/navigation';
import { read } from '@/lib/core/queries';
import { fmtDateTime } from '@/lib/format';
import type { EvidenceRow } from '@/lib/reports';
import { Action } from '@/components/action';
import { Attention } from '@/components/decisions/attention';
import { isId } from '@/components/stock/shared';
import { Facts, NextStep, PageHeader, Row, Section, StateBadge } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Challenge' };
type Challenge = {
  challenge: { id: string; ref: string; state: string; due_at: string; reviewer: string | null; raised_by?: string; person?: string; subject?: string; explanation?: string; raised_at?: string; effect?: string; decision_note?: string | null; source_ref?: string | null; decided_by_name?: string | null; decided_at?: string | null; task_id?: string | null };
  review_id?: string | null; record?: EvidenceRow | null; document?: { id: string; title: string } | null; can: { decide: boolean; assign: boolean };
};

export default async function ChallengePage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const v = isId(id) ? await read<Challenge | null>('get_review_challenge', { p_id: id }) : null;
  if (!v) notFound();
  const g = v.challenge, base = { challenge_id: g.id }, r = v.record;
  const yours = v.can.decide || (v.can.assign && !g.reviewer);
  const step = (
    <NextStep mine={yours} text={v.can.decide ? 'Compare both accounts with the source, then decide' : g.reviewer ? 'The independent reviewer decides' : 'Management names an independent reviewer'} holder={v.can.decide ? null : g.reviewer}>
      {v.can.decide ? <Action label="Decide" variant="primary" operation="review.decide_challenge" base={base} description="Your decision and its reason go to both sides. It never deletes the record." fields={[{ name: 'outcome', label: 'The challenge is', type: 'select', required: true, options: [{ value: 'upheld', label: 'Right' }, { value: 'partly', label: 'Partly right' }, { value: 'declined', label: 'Not right' }] }, { name: 'effect', label: 'This record', type: 'select', required: true, defaultValue: 'none', options: [{ value: 'none', label: 'Still counts' }, ...(g.task_id ? [{ value: 'exclude', label: 'Does not count, with the reason shown' }] : [])] }, { name: 'note', label: 'Reason', type: 'textarea', required: true }, { name: 'source_ref', label: 'Source you checked', help: 'Needed when the challenge is right or partly right.' }]} /> : null}
      {v.can.assign ? <Action label={g.reviewer ? 'Name another reviewer' : 'Name the reviewer'} variant={g.reviewer ? 'secondary' : 'primary'} operation="review.assign_reviewer" base={base} description="Somebody outside the review and outside the disputed work." fields={[{ name: 'reviewer_id', label: 'Reviewer', type: 'person', required: true, excludePersonIds: g.raised_by ? [g.raised_by] : [] }, { name: 'reason', label: 'Reason', type: 'textarea', required: true }]} /> : null}
    </NextStep>
  );
  return (
    <>
      <div>
        <PageHeader kicker={g.ref} title={g.subject ?? 'A challenge needs a reviewer'} back={{ href: '/results', label: 'My results' }} state={<StateBadge kind="challenge" state={g.state} />} />
        {g.state === 'open' ? (
          <Attention on={yours}>{step}</Attention>
        ) : null}
      </div>
      <div className={r ? 'mb-5 grid items-start gap-5 lg:grid-cols-2 [&>*]:mb-0' : ''}>
      {g.explanation ? (
        <Section title={`What ${g.person} says`} className="mb-5"><Row className="whitespace-pre-wrap">{g.explanation}</Row><Facts items={[['Raised', fmtDateTime(g.raised_at)], ['Proof', v.document ? <Link key="d" className="font-semibold text-brand underline-offset-4 hover:underline" href={`/documents/${v.document.id}`}>{v.document.title}</Link> : null], g.state === 'open' ? ['Decide by', fmtDateTime(g.due_at)] : null]} /></Section>
      ) : <Section className="mb-5"><p className="px-4 py-3 text-sm">You name the reviewer. What the challenge is about stays with the people of the review.</p></Section>}
      {r ? (
        <Section title="What the record says" className="mb-5">
          <Row className="flex flex-wrap items-center gap-2"><StateBadge kind="result" state={r.class} />{r.first_review ? <StateBadge kind="result" state={r.first_review} /> : null}<span className="font-semibold"><span className="num font-normal text-muted">{r.ref}</span> {r.title}</span></Row>
          <Facts items={[['First due', fmtDateTime(r.original_due_at)], ['Due', fmtDateTime(r.due_at)], ['Delivered', r.submitted_at ? fmtDateTime(r.submitted_at) : 'Not delivered'], ['Reviewer', r.reviewer], ['Review note', r.review_note], ['Held by', r.holders.map((h) => `${h.person} from ${fmtDateTime(h.from)}`).join(', ') || null]]} />
          {r.due_changes.map((d, i) => <Row key={i}>Due time changed {fmtDateTime(d.at)} by {d.by}, to {fmtDateTime(d.to)}{d.reason ? `. ${d.reason}` : ''}</Row>)}
          {r.holds.map((h) => <Row key={h.id}>Hold: {h.impact}, {fmtDateTime(h.from)} to {h.to ? fmtDateTime(h.to) : 'now'}</Row>)}
        </Section>
      ) : null}
      </div>
      {g.decided_at ? <Section title="Decision" className="mb-5"><Facts items={[['Decided', `${fmtDateTime(g.decided_at)} by ${g.decided_by_name}`], ['Reason', g.decision_note], ['Source', g.source_ref], ['The record', g.effect === 'exclude' ? 'Does not count' : 'Still counts']]} /></Section> : null}
      {v.review_id ? <p className="text-sm"><Link className="font-semibold text-brand underline" href={`/results/reviews/${v.review_id}`}>Back to the review</Link></p> : null}
    </>
  );
}
