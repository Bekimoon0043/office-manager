import * as React from 'react';
import type { Approval } from '@/lib/types';
import { GateList } from '@/components/decision';
import { Expandable } from '@/components/motion/expandable';
import { AttentionRing } from '@/components/motion/attention-ring';
import { Button } from '@/components/ui/button';
import { CARD, NextStep, Section } from '@/components/ui/display';
import { cn } from '@/lib/utils';
import { Decision, DecisionBody, mine } from './shared';

type Review = Approval | null | undefined;
type Item = { a: Review; children?: React.ReactNode };
const isOpen = (a: Review): a is Approval => a?.request.state === 'open';

/** A decision together with a way to the record it is about, further down the page. */
export const about = (a: Review, id: string): Item => ({ a, children: <p className="border-b border-rule px-4 py-2 text-sm"><a className="tap inline-flex min-h-11 items-center font-semibold text-brand hover:underline" href={`#${id}`}>See what it is about</a></p> });

/**
 * The open decisions of a record, once and first in the main column; the panel leads to #decision.
 * The reader's own are open to decide. Those of others are one line each with the person who holds
 * them, and open on demand.
 */
export function Decisions({ items }: { items: Item[] }) {
  const open = items.filter((x) => isOpen(x.a)), own = open.filter((x) => mine(x.a)), others = open.filter((x) => !mine(x.a));
  return (
    <>
      {own.map((x, i) => <Decision key={x.a!.request.id} id={i ? undefined : 'decision'} a={x.a}>{x.children}</Decision>)}
      {others.length ? (
        <Section id={own.length ? undefined : 'decision'} title="With others to decide" count={others.length} className="mb-5">
          {others.map(({ a, children }) => (
            <Expandable key={a!.request.id} startOpen={open.length === 1} summary={<span className="block text-sm"><span className="font-semibold">{a!.request.title}</span><span className="block text-muted">With {waitingOn(a) ?? 'nobody who may decide'}</span></span>}>
              <div className="-mx-4 -mt-1 -mb-4 border-t border-rule sm:-mx-5"><DecisionBody a={a!}>{children}</DecisionBody></div>
            </Expandable>
          ))}
        </Section>
      ) : null}
    </>
  );
}

/** A decision inside the card of its record. An open one stands at the top of the page, unless the page only lists records (all). */
export function Past({ a, all }: { a: Review; all?: boolean }) {
  if (!a || (isOpen(a) && !all)) return null;
  return <Expandable className="border-t border-b-0" startOpen={isOpen(a)} summary={<span className="text-sm text-muted">{isOpen(a) ? 'To decide' : 'Last decision'}: {a.request.title}</span>}><div className="-mx-4 sm:-mx-5"><GateList approval={a} /></div></Expandable>;
}

export const waitingOn = (a: Review) => (a ? [...new Set(a.gates.filter((g) => ['pending', 'held'].includes(g.state)).map((g) => g.waiting_on ?? 'nobody who may decide'))].join(' and ') : '') || null;

type Act = React.ReactElement<{ variant?: string }>;
const flat = (node: React.ReactNode): Act[] => React.Children.toArray(node).flatMap((x) => (!React.isValidElement(x) ? [] : x.type === React.Fragment ? flat((x as React.ReactElement<{ children?: React.ReactNode }>).props.children).map((y) => React.cloneElement(y, { key: `${x.key}${y.key}` })) : [x as Act]));
const as = (x: Act, variant: string) => (x.props.variant === variant ? x : React.cloneElement(x, { variant }));

/** The actions marked "primary", and apart from them everything else as plain buttons. */
export function divide(children: React.ReactNode) {
  const all = flat(children), main = all.filter((x) => x.props.variant === 'primary');
  return { main, more: all.filter((x) => !main.includes(x)) };
}

/** Everything else that may be done with a record. On every record it stands right after the next step. */
export function OtherActions({ children, className }: { children: React.ReactNode; className?: string }) {
  const all = flat(children);
  return all.length ? (
    <section aria-label="Other actions" className={cn(CARD, 'mb-5 px-4 py-3 print:hidden', className)}>
      <h2 className="mb-2 text-sm font-medium text-muted">Other actions</h2>
      <div className="flex flex-wrap items-start gap-2">{all}</div>
    </section>
  ) : null;
}

/**
 * The next step, and apart from it everything else that may be done here.
 * The panel holds only what its sentence says: a decision that waits, the place where the work is (to),
 * or the actions marked "primary". All other actions stand in their own card.
 */
export function StepPanel({ text, mine: own, idle, holder, reviews = [], decide, wait, to, children }: {
  text?: React.ReactNode; mine?: boolean; idle?: boolean; holder?: string | null;
  /** all reviews of the record; decide and wait replace the general sentences about an open one */
  reviews?: Review[]; decide?: string; wait?: string | null;
  to?: { href: string; label: string } | null | false; children?: React.ReactNode;
}) {
  const all = flat(children);
  const deciding = reviews.find((a) => mine(a));
  const open = deciding ?? (own ? undefined : reviews.find(isOpen));
  const main = open || to || idle ? [] : all.filter((x) => x.props.variant === 'primary');
  const more = all.filter((x) => !main.includes(x)).map((x) => (x.props.variant === 'primary' ? as(x, 'secondary') : x));
  const link = open ? { href: '#decision', label: deciding ? 'Go to the decision' : 'See the decision' } : to || null;
  const yours = Boolean(deciding || (own && !open));
  const panel = (
      <NextStep mine={yours} idle={idle && !open} holder={open ? (deciding ? null : waitingOn(open)) : idle ? null : holder}
        text={deciding ? decide ?? `Decide: ${deciding.request.title}.` : open ? wait ?? `A decision is open: ${open.request.title}.` : text}>
        {link ? <Button asChild variant={yours ? 'primary' : 'secondary'}><a href={link.href}>{link.label}</a></Button> : main.length ? main.map((x, i) => (i ? as(x, 'secondary') : x)) : null}
      </NextStep>
  );
  return (
    <>
      {yours && (text || link || main.length) ? <AttentionRing on={Boolean(deciding)}>{panel}</AttentionRing> : panel}
      <OtherActions>{more}</OtherActions>
    </>
  );
}
