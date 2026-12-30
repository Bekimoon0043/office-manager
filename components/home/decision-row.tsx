'use client';

import * as React from 'react';
import Link from 'next/link';
import { ArrowRight, Check, Clock3, Hourglass, X } from 'lucide-react';
import { peekDecision, type DecisionPeek } from '@/lib/peek';
import { fmtDateTime } from '@/lib/format';
import { stateLabel } from '@/lib/labels';
import { Expandable } from '@/components/motion/expandable';
import { EvidencePreview } from '@/components/evidence';
import { LinkPending } from '@/components/link-pending';
import { Button } from '@/components/ui/button';

export type DecisionItem = { id: string; /** where it is decided */ href: string; ref: string | null; title: string; step: string | null; due: string | null; dueTitle: string; late: boolean };

function Skeleton() {
  return (
    <div role="status" className="space-y-3 pt-1">
      <span className="sr-only">Loading the request</span>
      {['w-2/3', 'w-1/2', 'w-3/5'].map((w) => <span key={w} aria-hidden="true" className={`block h-3.5 rounded-full bg-sunken motion-safe:animate-[fade-in_400ms_ease-out] ${w}`} />)}
    </div>
  );
}

/** Who has to agree, in order, and how far it is. */
function Gates({ gates }: { gates: DecisionPeek['gates'] }) {
  return (
    <ol className="space-y-2">
      {gates.map((g) => {
        const s = stateLabel('gate', g.state);
        const Icon = g.decided_by ? (s.tone === 'danger' ? X : Check) : g.can_decide ? Clock3 : Hourglass;
        return (
          <li key={g.id} className="flex items-start gap-2.5">
            <span aria-hidden="true" className={`mt-px inline-flex size-5 shrink-0 items-center justify-center rounded-full ${g.can_decide ? 'bg-gold-soft text-gold-ink' : s.tone === 'ok' ? 'bg-ok-soft text-ok' : s.tone === 'danger' ? 'bg-danger-soft text-danger' : 'bg-sunken text-muted'}`}><Icon className="size-3" /></span>
            <span className="min-w-0">
              <span className="font-medium">{g.label ?? g.requirement}</span>
              <span className="block text-muted">{g.can_decide ? 'Your decision' : g.decided_by ? `${s.label}, ${g.decided_by}` : g.waiting_on ? `With ${g.waiting_on}` : s.label}{g.hold_reason ? `. ${g.hold_reason}` : ''}</span>
            </span>
          </li>
        );
      })}
    </ol>
  );
}

const SHOWN = 6;

function Peek({ p, href }: { p: DecisionPeek; href: string }) {
  return (
    <div className="enter space-y-4">
      <p className="text-muted">Asked by <span className="font-medium text-ink">{p.requestedBy ?? 'the platform'}</span>, <span className="num">{fmtDateTime(p.requestedAt)}</span>{p.control ? <span className="mt-1 block">{p.control}</span> : null}</p>
      {p.summary ? <p className="whitespace-pre-wrap">{p.summary}</p> : null}
      {p.unresolved ? <p className="rounded-sm bg-warn-soft px-3 py-2"><span className="font-semibold">Unresolved: </span>{p.unresolved}</p> : null}
      <div className="grid gap-x-8 gap-y-4 md:grid-cols-2">
        {p.facts.length ? (
          <dl className="space-y-1.5">
            {p.facts.slice(0, SHOWN).map(([k, v]) => <div key={k} className="grid grid-cols-[minmax(0,2fr)_minmax(0,3fr)] gap-3"><dt className="text-muted">{k}</dt><dd className="line-clamp-3 font-medium break-words">{v}</dd></div>)}
            {p.facts.length > SHOWN ? <div className="text-muted">{p.facts.length - SHOWN} more on the record</div> : null}
          </dl>
        ) : null}
        <Gates gates={p.gates} />
      </div>
      {p.evidence?.length ? (
        <ul aria-label="Evidence" className="flex flex-wrap gap-2">
          {p.evidence.map((e) => (
            <li key={e.revision_id} className="min-w-0 max-w-full">
              <EvidencePreview revisionId={e.revision_id} title={`${e.ref} ${e.title}`} label={`${e.ref} ${e.title}`} className="rounded-sm bg-paper px-3 ring-1 ring-rule" />
            </li>
          ))}
        </ul>
      ) : <p className="text-muted">{p.evidence ? 'No evidence was attached.' : 'The full request and its papers are on the record.'}</p>}
      <Button asChild variant="primary"><Link href={href} className="relative">Open to decide<ArrowRight aria-hidden="true" /><LinkPending /></Link></Button>
    </div>
  );
}

/** One request on Home. It opens in place to show what is asked; the decision is made on the record. */
export function DecisionRow({ d }: { d: DecisionItem }) {
  const [state, setState] = React.useState<{ peek?: DecisionPeek; error?: string }>({});
  const href = d.href;
  function load() {
    if (state.peek) return;
    setState({});
    peekDecision(d.id).then((r) => setState(r.ok ? { peek: r.peek } : { error: r.message }))
      .catch(() => setState({ error: 'The details could not be loaded. Check your connection and try again.' }));
  }
  return (
    <Expandable
      emphasis onOpen={load}
      summary={
        <>
          <span className="num block text-xs text-muted">{[d.ref, d.step].filter(Boolean).join(' · ')}</span>
          <span className="block text-[0.9375rem] leading-snug font-semibold break-words">{d.title}</span>
          {d.due ? <span className={`num mt-0.5 block text-sm ${d.late ? 'font-semibold text-danger' : 'text-muted'}`} title={d.dueTitle}>{d.due}</span> : null}
        </>
      }
      aside={
        <Link href={href} aria-label={`Open to decide: ${d.title}`} className="tap relative my-3 inline-flex items-center gap-1.5 rounded-sm px-3 text-sm font-semibold text-brand transition-colors duration-100 hover:bg-brand-soft">
          <span className="max-sm:hidden">Open to decide</span><span className="sm:hidden">Open</span><ArrowRight className="size-4" aria-hidden="true" /><LinkPending />
        </Link>
      }
    >
      <div className="text-sm">
        {state.peek ? <Peek p={state.peek} href={href} />
          : state.error ? <p role="alert" className="flex flex-wrap items-center gap-3"><span className="font-semibold text-danger">{state.error}</span><Button size="sm" variant="secondary" onClick={load}>Try again</Button></p>
            : <Skeleton />}
      </div>
    </Expandable>
  );
}
