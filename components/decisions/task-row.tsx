'use client';

import * as React from 'react';
import Link from 'next/link';
import { ArrowRight } from 'lucide-react';
import { EvidenceChips } from '@/components/decisions/evidence-list';
import { peekTask, type TaskPeek } from '@/components/decisions/task-peek';
import { LinkPending } from '@/components/link-pending';
import { Expandable } from '@/components/motion/expandable';
import { Button } from '@/components/ui/button';
import { Badge, StateBadge } from '@/components/ui/display';
import { fmtDateTime } from '@/lib/format';

export type TaskItem = { id: string; ref: string; title: string; state: string; owner: string | null; personal: boolean; due: string | null; late: string | null };

function Peek({ p }: { p: TaskPeek }) {
  return (
    <div className="enter space-y-4">
      {p.next ? <p><span className="block text-muted">Next step</span><span className="text-base font-semibold">{p.next}</span>{p.holder ? <span className="block text-muted">With {p.holder}</span> : null}</p> : null}
      {p.hold ? <p className="rounded-sm bg-danger-soft px-3 py-2"><span className="font-semibold">On hold: </span>{p.hold}</p> : null}
      {p.returned ? <p className="rounded-sm bg-warn-soft px-3 py-2 whitespace-pre-wrap"><span className="font-semibold">To correct: </span>{p.returned}</p> : null}
      <dl className="grid gap-x-8 gap-y-2 md:grid-cols-2">
        {([['Project', p.project], ['Reviewer', p.reviewer], ['Intended result', p.result], ['Accepted when', p.checklist]] as const).map(([k, v]) => v ? <div key={k}><dt className="text-muted">{k}</dt><dd className="line-clamp-4 whitespace-pre-wrap">{v}</dd></div> : null)}
      </dl>
      {p.submitted ? (
        <div className="space-y-2">
          <p><span className="num block text-muted">Delivered as R{String(p.submitted.revision).padStart(2, '0')}, {fmtDateTime(p.submitted.at)}{p.submitted.by ? ` by ${p.submitted.by}` : ''}</span><span className="whitespace-pre-wrap">{p.submitted.summary}</span></p>
          {p.submitted.evidence.length ? <EvidenceChips docs={p.submitted.evidence} /> : null}
        </div>
      ) : null}
    </div>
  );
}

/** One task in a list. It opens in place to show the next step; everything else is on the record. */
export function TaskRow({ t }: { t: TaskItem }) {
  const [state, setState] = React.useState<{ peek?: TaskPeek; error?: string }>({});
  function load() {
    if (state.peek) return;
    setState({});
    peekTask(t.id).then((r) => setState(r.ok ? { peek: r.peek } : { error: r.message }))
      .catch(() => setState({ error: 'The details could not be loaded. Check your connection and try again.' }));
  }
  return (
    <Expandable
      emphasis={Boolean(t.late)} onOpen={load}
      summary={
        <span className="flex flex-col gap-1.5 text-sm sm:flex-row sm:items-center sm:gap-4">
          <span className="min-w-0 flex-1">
            <span className="num block text-xs text-muted">{t.ref}{t.personal ? ' · Personal reminder' : ''}</span>
            <span className="block text-[0.9375rem] leading-snug font-semibold break-words">{t.title}</span>
            <span className="mt-0.5 flex flex-wrap gap-x-3 text-muted">
              {t.owner ? <span>{t.owner}</span> : null}
              {t.due ? <span className={`num ${t.late ? 'font-semibold text-danger' : ''}`}>Due {t.due}</span> : null}
            </span>
          </span>
          <span className="flex shrink-0 flex-wrap items-center gap-2 sm:flex-col sm:items-end">
            <StateBadge kind="task" state={t.state} />
            {t.late ? <Badge tone="danger">Overdue {t.late}</Badge> : null}
          </span>
        </span>
      }
      aside={
        <Link href={`/tasks/${t.id}`} aria-label={`Open ${t.ref} ${t.title}`} className="tap relative my-3 inline-flex min-h-11 items-center gap-1.5 rounded-sm px-3 text-sm font-semibold text-brand transition-colors duration-100 hover:bg-brand-soft">
          Open<ArrowRight className="size-4" aria-hidden="true" /><LinkPending />
        </Link>
      }
    >
      <div className="text-sm">
        {state.peek ? <Peek p={state.peek} />
          : state.error ? <p role="alert" className="flex flex-wrap items-center gap-3"><span className="font-semibold text-danger">{state.error}</span><Button size="sm" variant="secondary" onClick={load}>Try again</Button></p>
            : <p role="status" className="space-y-3"><span className="sr-only">Loading the task</span>{['w-2/3', 'w-1/2', 'w-3/5'].map((w) => <span key={w} aria-hidden="true" className={`block h-3.5 rounded-full bg-sunken ${w}`} />)}</p>}
      </div>
    </Expandable>
  );
}
