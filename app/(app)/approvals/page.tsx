import type { Metadata } from 'next';
import Link from 'next/link';
import { ArrowRight } from 'lucide-react';
import { loadDecisionDesk } from '@/lib/core/queries';
import { requestHref } from '@/lib/decisions';
import { fmtDateTime, fmtRelative } from '@/lib/format';
import { DeskSync } from '@/components/decisions/desk-sync';
import { Queue } from '@/components/decisions/queue';
import { RequestRecord } from '@/components/decisions/record';
import { LinkPending } from '@/components/link-pending';
import { Empty, PageHeader, RowLink, Section, StateBadge, Tabs } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Decisions' };

export default async function ApprovalsPage({ searchParams }: { searchParams: Promise<{ view?: string; request?: string }> }) {
  const sp = await searchParams;
  const { view, line, mine, others, closed, current, approval: a, next, names } = await loadDecisionDesk(sp);
  const tabs = [
    { key: 'mine', label: 'For me', href: '/approvals', count: mine.length },
    { key: 'all', label: 'All waiting', href: '/approvals?view=all', count: line.length },
    { key: 'closed', label: 'Decided', href: '/approvals?view=closed' },
  ];
  const head = <><PageHeader title="Decisions" /><Tabs current={view} tabs={tabs} /></>;

  if (view === 'closed') {
    return (
      <>
        {head}
        <Section title="Decided" count={closed.length}>
          {closed.length === 0 ? <Empty>No decided requests are visible to you.</Empty> : closed.map((r) => (
            <RowLink key={r.id} href={requestHref(r)} refText={`${r.ref} · ${r.action_code}`} title={r.title}
             meta={<span>Requested by {names.get(r.requested_by) ?? 'a colleague'}</span>}
              right={<><StateBadge kind="approval" state={r.state} /><span className="num text-muted">{fmtDateTime(r.closed_at)}</span></>} />
          ))}
        </Section>
      </>
    );
  }

  const at = (id: string) => `/approvals?${view === 'all' ? 'view=all&' : ''}request=${id}`;

  if (!current) {
    return (
      <>
        {head}
        <Section><Empty>{view === 'all' ? 'No decisions are waiting.' : <>Your desk is clear. No decision is waiting for you.{others.length ? <> <Link href="/approvals?view=all" className="font-semibold text-brand underline underline-offset-4">See what waits for others</Link></> : null}</>}</Empty></Section>
      </>
    );
  }

  return (
    <div data-wide="">
      {head}
       <DeskSync id={current} href={at(current)} record={line.find((q) => q.id === current)?.href ?? `/approvals/${current}`} explicit={Boolean(sp.request)} mine={mine.some((q) => q.id === current)} />
      <div className="grid items-start gap-5 lg:grid-cols-[19rem_minmax(0,1fr)] xl:grid-cols-[23rem_minmax(0,1fr)]">
        <nav aria-label="Requests waiting for a decision" data-queue="" className="flex min-w-0 flex-col gap-5 [&>*]:mb-0 [&>*]:shrink-0 lg:sticky lg:top-20 lg:-m-2 lg:max-h-[calc(100dvh-6rem)] lg:overflow-y-auto lg:p-2 lg:[scrollbar-width:thin]">
          <Section title="Waiting for my decision" count={mine.length}>
            {mine.length ? <Queue items={mine} current={current} at={at} /> : (
              <Empty>No decision is waiting for you.{view === 'mine' && others.length ? <> <Link href="/approvals?view=all" className="font-semibold text-brand underline underline-offset-4">See what waits for others</Link></> : null}</Empty>
            )}
          </Section>
          {view === 'all' ? (
            <Section title="With others" count={others.length}>{others.length ? <Queue items={others} current={current} at={at} /> : <Empty>Nothing waits for anybody else.</Empty>}</Section>
          ) : null}
        </nav>
        <section aria-label="Selected request" className="min-w-0 max-lg:hidden">
          {next ? (
            <Link href={at(next.id)} data-next="" className="tap group card card-lift enter relative mb-5 flex items-center gap-4 overflow-hidden rounded-lg px-5 py-3.5">
              <span className="min-w-0 flex-1">
                <span className="block text-sm font-medium text-gold-ink">Next for you{mine.length > 1 ? <span className="num text-muted">, 1 of {mine.length}</span> : null}</span>
                <span className="block truncate font-semibold">{next.title}</span>
              </span>
              {next.due ? <span className={`num shrink-0 text-sm ${next.overdue ? 'font-semibold text-danger' : 'text-muted'}`}>{next.overdue ? 'Was due' : 'Due'} {fmtRelative(next.due)}</span> : null}
              <ArrowRight aria-hidden="true" className="size-5 shrink-0 text-brand transition-transform duration-200 ease-(--ease-spring) group-hover:translate-x-1" /><LinkPending />
            </Link>
          ) : null}
          {a ? <div key={a.request.id} className="enter"><RequestRecord a={a} desk /></div>
            : <Section><Empty>This request is not available to you.</Empty></Section>}
        </section>
      </div>
    </div>
  );
}
