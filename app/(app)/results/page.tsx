import type { Metadata } from 'next';
import Link from 'next/link';
import { read } from '@/lib/core/queries';
import { fmtDate, fmtDateTime, todayInCompanyTz } from '@/lib/format';
import type { Evidence, ReviewBrief, Standard } from '@/lib/reports';
import { Action } from '@/components/action';
import { ExportButton } from '@/components/reports/export-button';
import { Period, dayParam } from '@/components/reports/period';
import { EvidenceView, ReviewRow } from '@/components/reports/shared';
import { AttentionRing } from '@/components/motion/attention-ring';
import { Expandable } from '@/components/motion/expandable';
import { SettledList } from '@/components/motion/settled-list';
import { Button } from '@/components/ui/button';
import { Badge, Empty, Facts, NextStep, Notice, PageHeader, RowLink, Section, Split, Tabs } from '@/components/ui/display';

export const metadata: Metadata = { title: 'My results' };
type Results = {
  from: string; to: string; evidence: Evidence; trial: boolean; standards: Standard[]; own: ReviewBrief[]; managed: ReviewBrief[];
  to_decide: Array<{ id: string; ref: string; subject: string; due_at: string }>; unassigned: Array<{ id: string; ref: string; due_at: string }>; commitments: Array<{ review_id: string; ref: string; what: string; due_on: string }>;
  can: { standard: boolean; prepare: boolean; lead_only: boolean }; managers: Array<{ id: string; name: string }>;
};

export default async function ResultsPage({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const sp = await searchParams, from = dayParam(sp.from), to = dayParam(sp.to), long = from && to && Date.parse(to) - Date.parse(from) > 92 * 86400000;
  const v = await read<Results>('my_results', { p_from: long ? null : from, p_to: long ? null : to });
  const leads = v.can.standard || v.can.prepare || v.managed.length > 0, view = leads && sp.view === 'team' ? 'team' : 'mine';
  const period = [{ name: 'period_from', label: 'From', type: 'date' as const, required: true }, { name: 'period_to', label: 'To', type: 'date' as const, required: true }];
  const mine = v.standards.filter((s) => s.mine), theirs = v.standards.filter((s) => !s.mine);
  // results that still need a confirmation come first, the rest are for reference
  const unread = mine.filter((s) => !s.accepted_at);
  // the employee's own move: an answer to a shared review comes before a confirmation
  const answer = v.own.find((r) => r.state === 'shared' && !r.responded_at);
  const step = view !== 'mine' ? null : answer ? (
    <NextStep mine text="Read your review and answer it."><Button asChild variant="primary"><Link href={`/results/reviews/${answer.id}`}>Open the review {answer.ref}</Link></Button></NextStep>
  ) : unread.length ? (
    <NextStep mine text="Read your expected results and confirm them."><Button asChild variant="primary"><a href="#standards">Go to the expected results</a></Button></NextStep>
  ) : null;
  return (
    <>
      <div>
        <PageHeader title="My results" actions={view === 'mine' ? <ExportButton base={{ kind: 'evidence', from: v.from, to: v.to }} label="Export my records" /> : undefined}>
          <p className="mt-2 max-w-2xl text-sm text-muted">{view === 'mine' ? 'What your manager would see about your work, record by record. Nobody is ranked and there is no total score.' : 'Agree the expected results first, then review the period together with the employee.'}</p>
        </PageHeader>
        {v.trial ? <Notice tone="info" title="Trial period">Reviews are on trial. A review made now has no effect on pay or position. Management ends the trial in the policy settings.</Notice> : null}
      </div>
      {step ? <AttentionRing on={Boolean(answer?.respond_by && new Date(answer.respond_by) < new Date())}>{step}</AttentionRing> : null}
      {v.to_decide.length ? <Section title="Challenges you decide" count={v.to_decide.length} className="mb-5">{v.to_decide.map((g) => <RowLink key={g.id} href={`/results/challenges/${g.id}`} emphasis refText={g.ref} title={g.subject} right={<span className="num text-muted">Decide by {fmtDateTime(g.due_at)}</span>} />)}</Section> : null}
      {v.unassigned.length ? <Section title="Challenges that need a reviewer" count={v.unassigned.length} className="mb-5">{v.unassigned.map((g) => <RowLink key={g.id} href={`/results/challenges/${g.id}`} emphasis refText={g.ref} title="Name an independent reviewer" right={<span className="num text-muted">Due {fmtDateTime(g.due_at)}</span>} />)}</Section> : null}
      {leads ? <Tabs current={view} tabs={[{ key: 'mine', label: 'Mine', href: '/results' }, { key: 'team', label: 'Reviews I lead', href: '/results?view=team', count: v.managed.filter((r) => r.state !== 'finalized').length }]} /> : null}

      {view === 'team' ? (
        <>
          <div className="mb-5 flex flex-wrap gap-2">
            {v.can.standard ? <Action label="Set expected results" variant="primary" operation="review.standard" description="Agreed before the period starts. The employee reads and confirms them." fields={[{ name: 'person_id', label: 'Employee', type: 'person', required: true }, ...period, { name: 'role_label', label: 'Role in this period', required: true }, { name: 'expectations', label: 'Expected results', type: 'textarea', required: true }, { name: 'evidence', label: 'What proves them', type: 'textarea', required: true }, { name: 'context', label: 'What must be considered', type: 'textarea', help: 'For example several projects at once or a new role.' }]} /> : null}
            {v.can.prepare ? <Action label="Prepare a review" operation="review.prepare" description="The period must be over. The platform collects the records. The employee sees them before any conclusion." fields={[{ name: 'person_id', label: 'Employee', type: 'person', required: true }, ...period, ...(v.can.lead_only ? [{ name: 'manager_id', label: 'Manager who decides', type: 'select' as const, required: true, options: v.managers.map((m) => ({ value: m.id, label: m.name })) }] : [])]} /> : null}
          </div>
          <Section title="Reviews" count={v.managed.length} className="mb-5">{v.managed.length ? <SettledList>{v.managed.map((r) => <ReviewRow key={r.id} x={r} showPerson />)}</SettledList> : <Empty>No review is in your hands.</Empty>}</Section>
          <Section title="Expected results you set" count={theirs.length}>{theirs.length ? theirs.map((s) => <StandardItem key={s.id} s={s} />) : <Empty>You have not set expected results yet.</Empty>}</Section>
        </>
      ) : (
        <>
          {unread.length ? <Section id="standards" title="Expected results" count={mine.length} className="mb-5">{mine.map((s) => <StandardItem key={s.id} s={s} />)}</Section> : null}
          <Split
            sideLabel="Reviews and expected results"
            side={
              <>
                {v.commitments.length ? <Section title="Agreed in your reviews" count={v.commitments.length}>{v.commitments.map((c, i) => <RowLink key={i} href={`/results/reviews/${c.review_id}`} refText={c.ref} title={c.what} right={<span className="num text-muted">By {fmtDate(c.due_on)}</span>} />)}</Section> : null}
                <Section title="My reviews" count={v.own.length}>{v.own.length ? v.own.map((r) => <ReviewRow key={r.id} x={r} />) : <Empty>No review was shared with you.</Empty>}</Section>
                {unread.length ? null : <Section id="standards" title="Expected results" count={mine.length}>{mine.length ? mine.map((s) => <StandardItem key={s.id} s={s} />) : <Empty>No expected results are agreed with you yet.</Empty>}</Section>}
              </>
            }
          >
            <Period from={v.from} to={v.to} today={todayInCompanyTz()} />
            {long ? <Notice tone="warn">Choose a period of at most three months. This month is shown.</Notice> : null}
            <EvidenceView e={v.evidence} />
          </Split>
        </>
      )}
    </>
  );
}

function StandardItem({ s }: { s: Standard }) {
  // what is not confirmed yet is open to read; the rest opens on demand
  return (
    <Expandable
      startOpen={s.mine && !s.accepted_at} emphasis={s.mine && !s.accepted_at}
      summary={<span className="flex flex-wrap items-center gap-2 text-sm"><span className="num text-muted">{s.ref}</span><span className="font-semibold">{s.mine ? '' : `${s.person}, `}{fmtDate(s.period_from)} to {fmtDate(s.period_to)}</span>{s.accepted_at ? <Badge tone="ok">Confirmed</Badge> : <Badge tone="warn">Not confirmed yet</Badge>}{s.set_late ? <Badge tone="warn">Set after the period began</Badge> : null}</span>}
    >
      <Facts className="px-0! py-0!" items={[['Role', s.role_label], ['Expected', s.expectations], ['Proof', s.evidence], ['Considered', s.context], ['Set', `${fmtDateTime(s.set_at)} by ${s.set_by_name}`], ['Comment', s.comment]]} />
      {s.mine && !s.accepted_at ? <p className="pt-3"><Action label="Confirm I read them" variant="primary" operation="review.accept_standard" base={{ standard_id: s.id }} fields={[{ name: 'comment', label: 'Comment', type: 'textarea', help: 'Write here if you see something differently.' }]} /></p> : null}
    </Expandable>
  );
}
