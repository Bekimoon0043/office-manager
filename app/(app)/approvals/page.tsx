import type { Metadata } from 'next';
import Link from 'next/link';
import { ArrowRight } from 'lucide-react';
import { read } from '@/lib/session';
import type { Approval } from '@/lib/types';
import { compareDecisions, requestHref } from '@/lib/decisions';
import { createClient } from '@/lib/supabase/server';
import { peopleNames } from '@/lib/data';
import { fmtDateTime, fmtRelative } from '@/lib/format';
import { DeskSync } from '@/components/decisions/desk-sync';
import { Queue, type QueueItem } from '@/components/decisions/queue';
import { RequestRecord } from '@/components/decisions/record';
import { LinkPending } from '@/components/link-pending';
import { isId } from '@/components/stock/shared';
import { Empty, PageHeader, RowLink, Section, StateBadge, Tabs } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Decisions' };

type Decision = {
  request_id: string; ref: string; title: string; action: string; requirement: string; label: string | null; state: string;
  opened_at: string | null; due_at: string | null; overdue: boolean | null; hold_reason: string | null; waiting_on: string | null; mine: boolean;
};

/** One line per request: the steps that are mine, or those it still waits for. In the order every page uses. */
function inLine(gates: Decision[], asked: Map<string, string>, hrefs: Map<string, string>): QueueItem[] {
  const by = new Map<string, Decision[]>();
  for (const g of gates) by.set(g.request_id, [...(by.get(g.request_id) ?? []), g]);
  const min = (xs: Array<string | null>) => xs.filter((x): x is string => Boolean(x)).sort()[0] ?? null;
  return [...by.values()].map((all) => {
    const own = all.filter((g) => g.mine && g.state === 'pending'), shown = own.length ? own : all;
    return {
      id: all[0].request_id, href: hrefs.get(all[0].request_id) ?? `/approvals/${all[0].request_id}`, ref: all[0].ref, title: all[0].title, mine: own.length > 0, held: shown.some((g) => g.state === 'held'), overdue: shown.some((g) => g.overdue),
      due: min(shown.map((g) => g.due_at)), opened: min(shown.map((g) => g.opened_at)), requester: asked.get(all[0].request_id) ?? null,
      steps: shown.map((g) => g.label ?? g.requirement), holders: [...new Set(shown.map((g) => g.waiting_on).filter((x): x is string => Boolean(x)))],
    };
  }).sort(compareDecisions);
}

export default async function ApprovalsPage({ searchParams }: { searchParams: Promise<{ view?: string; request?: string }> }) {
  const sp = await searchParams;
  const view = sp.view === 'all' || sp.view === 'closed' ? sp.view : 'mine';
  const supabase = await createClient();
  const [dash, names, { data: requests }] = await Promise.all([
    read<{ decisions: Decision[] }>('dashboard'),
    peopleNames(),
    supabase.from('approval_requests').select('id, requested_by, subject_type, subject_id').eq('state', 'open').limit(1000),
  ]);
  const line = inLine(dash.decisions, new Map((requests ?? []).map((r) => [r.id as string, names.get(r.requested_by as string) ?? 'a colleague'])),
    new Map((requests ?? []).map((r) => [r.id as string, requestHref(r as { id: string; subject_type: string; subject_id: string })])));
  const mine = line.filter((q) => q.mine), others = line.filter((q) => !q.mine);
  const tabs = [
    { key: 'mine', label: 'For me', href: '/approvals', count: mine.length },
    { key: 'all', label: 'All waiting', href: '/approvals?view=all', count: line.length },
    { key: 'closed', label: 'Decided', href: '/approvals?view=closed' },
  ];
  const head = <><PageHeader title="Decisions" /><Tabs current={view} tabs={tabs} /></>;

  if (view === 'closed') {
    const { data } = await supabase
      .from('approval_requests')
      .select('id, ref, title, state, action_code, requested_by, closed_at, subject_type, subject_id')
      .neq('state', 'open')
      .order('closed_at', { ascending: false })
      .limit(100);
    const closed = (data ?? []) as Array<{ id: string; ref: string; title: string; state: string; action_code: string; requested_by: string; closed_at: string | null; subject_type: string; subject_id: string }>;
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
  const asked = sp.request && isId(sp.request) ? sp.request : null;
  const current = asked ?? (view === 'all' ? line : mine)[0]?.id ?? null;
  const a = current ? await read<Approval | null>('get_approval', { p_id: current }) : null;
  // the request on the desk is settled or with others: offer the next one that is mine
  const next = !mine.some((q) => q.id === current) ? mine[0] : undefined;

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
      <DeskSync id={current} href={at(current)} record={line.find((q) => q.id === current)?.href ?? `/approvals/${current}`} explicit={Boolean(asked)} mine={mine.some((q) => q.id === current)} />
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
