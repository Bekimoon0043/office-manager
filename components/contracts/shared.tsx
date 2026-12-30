import type { ReactNode } from 'react';
import Link from 'next/link';
import { ChevronDown } from 'lucide-react';
import { fmtDate, fmtDateTime } from '@/lib/format';
import { CERT_KINDS, CHANNELS, CONTRACT_KINDS, END_KINDS, INSTRUCTIONS, NOTICE_KINDS, PARTS, PROOFS, REPLY_KINDS, ROUTES, SECURITY_KINDS, type Cert, type Clock, type ComEvent, type ComMe, type ComNotice, type ContractBrief, type Offer, type OfferFull, type Permit, type Position, type Recipient, type Security, type TimePosition } from '@/lib/contracts';
import { read } from '@/lib/session';
import { choose } from '@/lib/stock';
import { Action, type FieldSpec, type Option } from '@/components/action';
import { Meters } from '@/components/buying/meters';
import { amount, money, MoneyFigures, paper, YES } from '@/components/buying/shared';
import { DocRef, LINK, note, pick, text } from '@/components/engineering/shared';
import { day, qty } from '@/components/stock/shared';
import { cn } from '@/lib/utils';
import { Badge, CARD, RowLink, Section, StateBadge } from '@/components/ui/display';
import { Past } from '@/components/buying/steps';

export const choices = (kind: string, a?: string | null) => read<Option[]>('contract_choices', { p_kind: kind, p_a: a ?? null });
export const person = (name: string, label: string, v?: string | null, o: Partial<FieldSpec> = {}): FieldSpec => ({ name, label, type: 'person', defaultValue: v ?? '', required: true, ...o });
export const moment = (name: string, label: string, o: Partial<FieldSpec> = {}): FieldSpec => ({ name, label, type: 'datetime', required: true, ...o });
export const check = (name: string, label: string, o: Partial<FieldSpec> = {}): FieldSpec => ({ name, label, type: 'checkbox', ...o });
export const days = (n: number | null | undefined) => `${Number(n ?? 0)} ${Math.abs(Number(n ?? 0)) === 1 ? 'day' : 'days'}`;
export const ITEM = 'border-b border-rule px-4 py-3 text-sm';

const Late = ({ on, children }: { on: boolean; children: ReactNode }) => <span className={on ? 'num font-semibold text-danger' : 'num text-muted'}>{children}</span>;

export const recipientRows = (rows: Array<Record<string, string>> = [{}]): FieldSpec => ({
  name: 'recipients', label: 'Who must receive it', type: 'rows', required: true, defaultRows: rows, help: 'Take the address and the way of sending from the contract.',
  columns: [{ name: 'name', label: 'Name' }, { name: 'address', label: 'Address' }, { name: 'channel', label: 'Sent by, for example courier' }, { name: 'proof', label: 'Proof the contract asks for', options: choose(PROOFS), optional: true }, { name: 'copy_only', label: 'Only a copy, no proof needed', options: YES, optional: true }],
});

export function ClockRow({ k, showProject = true }: { k: Clock; showProject?: boolean }) {
  const live = ['unverified', 'running'].includes(k.state);
  const at = k.due_at ?? k.earliest_at;
  return <RowLink href={`/contracts/deadlines/${k.id}`} emphasis={live && (k.missed || k.state === 'unverified' || Boolean(k.recheck))} refText={`${k.ref} · clause ${k.clause}`} title={k.title}
    meta={<>{showProject ? <span>{k.project}</span> : null}{k.event ? <span>{k.event}</span> : null}<span>With {k.owner}</span>{k.recheck ? <span className="font-semibold text-danger">Check again</span> : null}</>}
    right={<><StateBadge kind="com_clock" state={k.state} />{at ? <Late on={k.missed}>{k.state === 'done' ? `Met ${fmtDateTime(k.done_at)}` : `${k.due_at ? 'By' : 'Could end'} ${fmtDateTime(at)}`}</Late> : <span className="text-muted">No starting time yet</span>}</>} />;
}
export function EventRow({ e, showProject = true }: { e: ComEvent; showProject?: boolean }) {
  const open = e.parts.filter((p) => p.state === 'open');
  return <RowLink href={`/contracts/events/${e.id}`} emphasis={e.state === 'new' || Boolean(e.urgent) || open.some((p) => p.late)} refText={`${e.ref} · ${CHANNELS[e.channel]}`} title={e.title}
    meta={<>{showProject ? <span>{e.project}</span> : null}<span>{e.person}, {e.location}</span><span className={e.instruction === 'unconfirmed' && e.state !== 'closed' ? 'font-semibold' : ''}>{INSTRUCTIONS[e.instruction]}</span>{open.length ? <span>Open: {open.map((p) => PARTS[p.kind].toLowerCase()).join(', ')}</span> : null}</>}
    right={<><StateBadge kind="com_event" state={e.state} />{e.urgent && ['new', 'open'].includes(e.state) ? <Badge tone="danger">Urgent</Badge> : null}{e.disputed ? <Badge tone="danger">In dispute</Badge> : null}<span className="num text-muted">{fmtDate(e.happened_at)}</span></>} />;
}
export function NoticeRow({ n }: { n: ComNotice }) {
  return <RowLink href={`/contracts/notices/${n.id}`} emphasis={['returned', 'signed'].includes(n.state)} refText={`${n.ref} · ${NOTICE_KINDS[n.kind]}`} title={n.title} meta={<><span>{n.project}</span>{n.state === 'signed' && n.waiting ? <span className="font-semibold">{n.waiting} {n.waiting === 1 ? 'recipient' : 'recipients'} without checked proof</span> : null}</>}
    right={<><StateBadge kind="com_notice" state={n.state} />{n.served_at ? <span className="num text-muted">{fmtDateTime(n.served_at)}</span> : n.deadline ? <Late on={new Date(n.deadline) < new Date()}>By {fmtDateTime(n.deadline)}</Late> : null}</>} />;
}
export const offerValue = (f: Offer, n: number | undefined) => (n === undefined ? null : f.unit === 'days' ? days(n) : money(n, f.currency));
export function OfferRow({ f }: { f: Offer }) {
  return <RowLink href={`/contracts/open/com_offer/${f.id}`} emphasis={f.late || ['signed', 'returned'].includes(f.state)} refText={`${f.ref} · revision ${f.revision}`} title={f.title} meta={<><span>{f.project}</span><span>With {f.owner}</span>{f.undecided ? <span className="num">{offerValue(f, f.undecided)} not decided</span> : null}</>}
    right={<><StateBadge kind="com_offer" state={f.state} />{f.offered !== undefined ? <span className="num font-semibold">{offerValue(f, f.offered)}</span> : null}{f.state === 'sent' ? <Late on={f.late}>Answer by {fmtDate(f.respond_by)}</Late> : null}</>} />;
}
export function PermitRow({ t }: { t: Permit }) {
  return <RowLink href={`/contracts/variations/${t.variation_id}`} refText={`${t.ref} · ${t.package}`} title={t.scope} emphasis={t.route === 'price_open'} meta={<><span>{t.project}</span><span className="font-semibold text-ink">Only in {t.location}</span><span>{t.lines.join(', ')}</span><span>With {t.owner}</span>{t.route === 'price_open' ? <span className="font-semibold">Price still open</span> : null}</>}
    right={<><StateBadge kind="com_check" state={t.state} /><span className="num text-muted">Until {fmtDate(t.expires_on)}</span></>} />;
}
export function CertRow({ t, showProject = true }: { t: Cert; showProject?: boolean }) {
  return <RowLink href={`/contracts/payments/${t.id}`} emphasis={t.late || ['returned', 'ready'].includes(t.state)} refText={`${t.certificate_no ?? t.ref} · ${CERT_KINDS[t.kind]}`} title={t.period} meta={<><span>{showProject ? `${t.project}, ` : ''}{t.contract}</span>{t.state === 'certified' && !t.invoice_no && Number(t.open) > 0 ? <span className="font-semibold">No invoice yet</span> : null}</>}
    right={<><StateBadge kind="com_cert" state={t.state} /><span className="num font-semibold">{t.state === 'certified' ? Number(t.open) > 0 ? `${money(t.open, t.currency)} open` : 'Paid' : money(t.applied_total, t.currency)}</span>{t.state === 'certified' && Number(t.open) > 0 && t.due_on ? <Late on={t.late}>Due {fmtDate(t.due_on)}</Late> : null}</>} />;
}
export function ContractRow({ c, showProject = true }: { c: ContractBrief; showProject?: boolean }) {
  const p = c.position;
  return <RowLink href={`/contracts/${c.id}`} emphasis={['draft', 'returned'].includes(c.state)} refText={`${c.ref} · ${c.number}`} title={c.title} meta={<>{showProject ? <span>{c.project}</span> : null}<span>{CONTRACT_KINDS[c.kind]}, {c.counterparty}</span>{c.events ? <span>{c.events} open {c.events === 1 ? 'event' : 'events'}</span> : null}{p && Number(p.undecided) ? <span className="num">{money(p.undecided, p.currency)} waits for an answer</span> : null}</>}
    right={<><StateBadge kind="com_contract" state={c.state} />{p ? <span className="num font-semibold">{money(p.current, p.currency)}</span> : null}{c.time.current_on ? <span className="num text-muted">Complete by {fmtDate(c.time.current_on)}</span> : null}</>} />;
}

/** Work certified against the contract of today, and receipts against what the certificates make payable. */
export function PositionMeters({ p }: { p: Position }) {
  const m = (n: number) => money(n, p.currency), payable = Number(p.received) + Number(p.unpaid);
  return <>
    <Meters whole={Number(p.current)} items={[{ label: 'Work certified of the contract today', value: Number(p.certified), text: `${m(p.certified)} of ${m(p.current)}` }]} />
    <Meters whole={payable} items={[{ label: 'Received of what is certified for payment', value: Number(p.received), text: `${m(p.received)} of ${m(payable)}`, tone: 'ok' }]} />
  </>;
}

/** Signed, agreed, asked for, certified and received are different amounts and never share a line. */
/**
 * A part of a long record as one line with its number, open on demand. The browser opens it by
 * itself when a link leads to something inside it.
 */
export function Fold({ title, count, action, open, children }: { title: ReactNode; count?: number; action?: ReactNode; open?: boolean; children: ReactNode }) {
  return (
    <section className={cn(CARD, 'mb-5 overflow-hidden')}>
      <details open={open} className="group/fold print:[&::details-content]:block print:[&::details-content]:[content-visibility:visible]">
        <summary className="flex min-h-14 cursor-pointer list-none items-center gap-2 px-4 py-3 hover:bg-ground focus-visible:-outline-offset-2 sm:px-5 [&::-webkit-details-marker]:hidden">
          <h2 className="text-base">{title}</h2>
          {count !== undefined ? <span className="num rounded-full bg-sunken px-2 text-xs leading-5 font-medium text-muted">{count}</span> : null}
          <ChevronDown aria-hidden="true" className="ml-auto size-4.5 shrink-0 text-muted transition-transform duration-300 ease-(--ease-spring) group-open/fold:rotate-180" />
        </summary>
        <div className="border-t border-rule [&>:last-child]:border-b-0">{action ? <div className="border-b border-rule px-4 py-3 empty:hidden sm:px-5 print:hidden">{action}</div> : null}{children}</div>
      </details>
    </section>
  );
}

export function PositionFigures({ p, t }: { p: Position; t?: TimePosition }) {
  const m = (n: number) => money(n, p.currency);
  return <>
    <PositionMeters p={p} />
    <MoneyFigures items={[['signed at the start', m(p.original)], ['agreed changes', `${Number(p.additions) - Number(p.omissions) >= 0 ? '+' : ''}${m(Number(p.additions) - Number(p.omissions))}`], ['contract today', m(p.current)], ['asked for, not decided', m(p.undecided), Number(p.contested) > 0]]} />
    <MoneyFigures items={[['work certified', m(p.certified)], ['received, with the advance', m(p.received)], ['certified, not paid', m(p.unpaid), Number(p.unpaid) > 0], ['retention withheld', m(p.retention_open)]]} />
    <p className="border-b border-rule px-4 py-3 text-sm text-muted">{[t?.current_on ? `Complete by ${fmtDate(t.current_on)}${Number(t.days) ? `, ${days(t.days)} more than signed` : ''}.` : null, t && Number(t.undecided) ? `${days(t.undecided)} asked for and not decided.` : null, Number(p.contested) ? `${m(p.contested)} is in dispute.` : null, Number(p.advance_open) ? `${m(p.advance_open)} of the advance is still to be recovered.` : null, Number(p.unmatched) ? `${m(p.unmatched)} received is not assigned to a certificate.` : null, p.tax_basis === 'included' ? 'Amounts include tax.' : 'Contract amounts are without tax.'].filter(Boolean).join(' ')}</p>
  </>;
}

/** Each recipient with every attempt. One failed recipient never hides the others. */
export function Recipients({ rows, project, cls, can, me }: { rows: Recipient[]; project: string; cls: string; can: { send: boolean; check: boolean }; me: string }) {
  return <>{rows.map((r) => (
    <div key={r.id} className={ITEM}>
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div className="min-w-0 flex-1 basis-56"><p className="font-semibold">{r.name} {r.required ? null : <span className="font-normal text-muted">copy only</span>}</p><p className="text-muted">{r.channel}, {r.address}. {r.required ? `${PROOFS[r.proof]}.` : ''}</p></div>
        {r.checked_by ? <Badge tone="ok">Delivered {fmtDateTime(r.proved_at)}</Badge> : r.provable && r.required ? <Badge tone="warn">Proof to check</Badge> : r.attempts.length && r.attempts.every((a) => a.failed) ? <Badge tone="danger">Not delivered</Badge> : r.attempts.length ? <Badge tone="warn">{r.required ? 'Sent, no proof yet' : 'Sent'}</Badge> : <Badge>Not sent</Badge>}
      </div>
      {r.attempts.map((a) => <div key={a.id} className="mt-2 flex flex-wrap items-start justify-between gap-2 rounded-sm bg-ground px-3 py-2">
        <div className="min-w-0 flex-1 basis-56"><p className="num">{fmtDateTime(a.sent_at)}, {a.channel}, {a.reference}{a.by ? `, by ${a.by}` : ''}</p>{a.failed ? <p className="font-semibold text-danger">Failed: {a.note}</p> : a.note ? <p>{a.note}</p> : null}{a.delivered_at ? <p>Arrived {fmtDateTime(a.delivered_at)}</p> : null}{a.acknowledged_at ? <p>Acknowledged {fmtDateTime(a.acknowledged_at)}</p> : null}<DocRef doc={a.proof ?? a.document} files /></div>
        {can.send && !a.failed && !r.checked_by ? <Action size="sm" label="Record the proof" operation="proof.record" base={{ dispatch_id: a.id }} fields={[moment('delivered_at', 'Arrived at', { required: r.proof === 'delivery' }), moment('acknowledged_at', 'Acknowledged at', { required: r.proof === 'acknowledgment' }), paper('Receipt or acknowledgment', { project, cls, required: true })]} /> : null}
      </div>)}
      {r.checked_by ? <p className="mt-2 text-muted">Checked by {r.checked_by}: {r.check_note}</p> : null}
      <div className="mt-2 flex flex-wrap gap-2 empty:hidden">
        {can.send && !r.checked_by ? <Action size="sm" variant={r.attempts.length ? 'secondary' : 'primary'} label={r.attempts.length ? 'Record another attempt' : 'Record sending'} title={`Sent to ${r.name}`} operation="proof.send" base={{ recipient_id: r.id }} description="Record what you did outside this app. Earlier attempts stay." fields={[text('channel', 'Sent by', r.channel, { required: true, help: `The contract asks for: ${r.channel}.` }), text('reference', 'Tracking or register number', '', { required: true }), moment('sent_at', 'Sent at'), pick('result', 'Result', [{ value: 'sent', label: 'It was sent' }, { value: 'failed', label: 'It failed' }], { required: true, defaultValue: 'sent' }), note('What went wrong', false), paper('Sending slip', { project, cls })]} /> : null}
        {can.check && r.required && r.provable && !r.checked_by && r.sender_id !== me ? <Action size="sm" variant="primary" label="Confirm the delivery" operation="proof.check" base={{ recipient_id: r.id }} description="Open the receipt first. Confirm only if it shows this recipient, this paper and the time." fields={[note('What the proof shows')]} /> : null}
      </div>
    </div>
  ))}</>;
}

export async function submissionFields(o: { project: string; me: string; usable?: Option[]; money: boolean; cls: string }): Promise<FieldSpec[]> {
  return [
    ...(o.usable?.length ? [pick('concession_id', 'Use an approved concession', o.usable)] : []), text('contents', 'What the package contains', '', { type: 'textarea', required: true }), paper('Exact package that will be sent', { project: o.project, cls: o.cls, required: true }),
    recipientRows(), day('respond_by', 'Answer expected by', '', { required: true }), ...(o.money ? [day('valid_until', 'Our offer is valid until'), text('tax_percent', 'Tax on top, in percent', '', { type: 'number', help: 'Shown to the client. Leave it empty if the tax is included.' })] : []), person('owner_id', 'Who follows the answer', o.me),
  ];
}

export async function Offers({ rows, me, can, project, contract, cls, kind }: { rows: OfferFull[]; me: ComMe; can: { send: boolean; reply: boolean }; project: string; contract: string; cls: string; kind: 'money' | 'days' }) {
  const people = can.reply ? await choices('mandates', contract) : [];
  return <>{rows.map((f, i) => {
    const v = (n: number | undefined) => offerValue(f, n);
    const lines = f.lines ?? [];
    const live = ['sent', 'answered'].includes(f.state);
    const open = lines.filter((l) => Number(l.undecided) !== 0 || l.contested);
    const unit = kind === 'days' ? 'days' : f.currency ?? '';
    return (
      <Section key={f.id} id={`offer-${f.id}`} title={<>Sent to the client, revision {f.revision} <span className="num text-sm font-normal text-muted">{f.ref}</span></>} action={<StateBadge kind="com_offer" state={f.state} />} className="mb-5">
        {f.offered === undefined ? <p className={ITEM}>Answer expected by {fmtDate(f.respond_by)}. The amounts are shown to the people who work with prices.</p> : <>
          <Past a={i === 0 && f.state === 'returned' ? f.review : null} />
          <MoneyFigures items={[...(Number(f.concession) ? [['before the concession', v(f.full)], ['concession', v(f.concession)]] as Array<[string, ReactNode]> : []), ['asked for', v(f.offered)], ['accepted', v(f.accepted)], ['not decided', v(f.undecided), f.late], ...(Number(f.rejected) ? [['refused', v(f.rejected), true]] as Array<[string, ReactNode, boolean]> : []), ...(Number(f.withdrawn) ? [['given up', v(f.withdrawn)]] as Array<[string, ReactNode]> : [])]} />
          {lines.map((l) => <div key={l.id} className={`${ITEM} flex flex-wrap items-start justify-between gap-3`}><span className="min-w-0 font-semibold">{l.label}{l.quantity ? <span className="num font-normal text-muted"> {qty(l.quantity)}</span> : null}</span><span className="num text-right">{v(l.offered)}{Number(l.concession) ? <span className="block text-muted">after {v(l.concession)} concession</span> : null}{Number(l.accepted) ? <span className="block text-ok">{v(l.accepted)} accepted</span> : null}{Number(l.rejected) ? <span className="block text-danger">{v(l.rejected)} refused{l.contested ? ', we dispute it' : ''}</span> : null}{live && Number(l.undecided) ? <span className="block">{v(l.undecided)} not decided</span> : null}</span></div>)}
          <p className={`${ITEM} text-muted`}>{f.contents} <DocRef doc={f.document ?? null} files />{f.valid_until ? ` Valid until ${fmtDate(f.valid_until)}.` : ''} Answer expected by {fmtDate(f.respond_by)}, followed by {f.owner}.{f.decision_note ? ` ${f.decision_note}` : ''}</p>
          <Recipients rows={f.recipients ?? []} project={project} cls={cls} me={me.id} can={{ send: can.send && ['signed', 'sent'].includes(f.state), check: me.checker && live }} />
          {f.replies?.map((r) => <div key={r.id} id={`reply-${r.id}`}><div className={ITEM}><div className="flex flex-wrap items-start justify-between gap-3"><p className="font-semibold">{REPLY_KINDS[r.kind]}, {r.reference} <span className="num font-normal text-muted">{fmtDateTime(r.received_at)}</span></p><StateBadge kind="com_check" state={r.state} /></div><p>{r.summary}</p>{r.conditions ? <p>Conditions: {r.conditions}</p> : null}<p className="text-muted">{r.person}{r.decision_note ? ` ${r.decision_note}` : ''}</p><DocRef doc={r.document} files /></div><Past a={r.review} /></div>)}
          <div className="flex flex-wrap gap-2 px-4 py-3 empty:hidden">
            {can.reply && live && open.length && !f.replies?.some((r) => r.state === 'review') ? <Action label="Record an answer" variant="primary" operation="reply.save" base={{ offer_id: f.id }} description="Only a decision of an authorized person, checked by us, changes the contract. Agreed quantities or a counteroffer do not." fields={[
              pick('kind', 'What it is', choose(REPLY_KINDS), { required: true }), text('reference', 'Number or date of their letter', '', { required: true }), moment('received_at', 'Received at'), pick('mandate_id', 'Decided by', people, { help: 'The person must be recorded with this authority in the contract.' }), text('summary', 'What it says', '', { type: 'textarea', required: true }),
              { name: 'lines', label: `Result for each line (${unit})`, type: 'rows', help: 'For a decision or withdrawal. Leave out what is not decided. A credit stays negative.', defaultRows: open.map((l) => ({ offer_line_id: l.id })), columns: [{ name: 'offer_line_id', label: 'Line', options: open.map((l) => ({ value: l.id, label: `${l.label}, ${v(l.contested ? Number(l.offered) - Number(l.accepted) - Number(l.withdrawn) : l.undecided)}` })) }, { name: 'accepted', label: 'Accepted', optional: true }, ...(kind === 'money' ? [{ name: 'quantity', label: 'Accepted quantity, if only a part', optional: true }] : []), { name: 'rejected', label: 'Refused', optional: true }, { name: 'contested', label: 'We dispute the refusal', options: YES, optional: true }, { name: 'withdrawn', label: 'We give up', optional: true }] },
              text('conditions', 'Conditions they set', '', { type: 'textarea' }), check('conditions_met', 'All these conditions are met'), check('late_ok', 'They confirm that the ended offer still holds'), paper('Their letter', { project, cls, required: true }),
            ]} /> : null}
            {can.send && ['review', 'returned', 'signing', 'signed'].includes(f.state) ? <Action label="Withdraw this revision" operation="submission.cancel" base={{ offer_id: f.id }} fields={[note('Reason')]} /> : null}
          </div>
        </>}
      </Section>
    );
  })}</>;
}

export function PermitItem({ t, can, above }: { t: Permit; can: boolean; /** the page shows an open decision at its top */ above?: boolean }) {
  return (
    <div className={ITEM}>
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div className="min-w-0 flex-1 basis-56"><p className="font-semibold">{t.scope}</p><p className="font-semibold">Only in {t.location}, lines {t.lines.join(', ')}</p><p className="num text-muted">{t.ref}, {t.package}, {t.owner}, until {fmtDate(t.expires_on)}. {ROUTES[t.route]}.{t.ceiling !== undefined ? ` At most ${money(t.ceiling, t.currency)} from ${t.budget}.` : ''}</p>{t.risk ? <p>Risk: {t.risk}</p> : null}{t.end_note ? <p>Ended: {t.end_note}</p> : null}</div>
        <div className="ml-auto flex flex-col items-end gap-2"><StateBadge kind="com_check" state={t.state} />{can && t.state === 'active' ? <Action size="sm" label="End this work" operation="work.end" base={{ permit_id: t.id }} fields={[note('Why it ends')]} /> : null}</div>
      </div>
      {t.review ? <div className="-mx-4 mt-3 empty:hidden"><Past a={t.review} all={!above} /></div> : null}
    </div>
  );
}

export function SecurityItem({ s, me, can, project, renewals, showContract }: { s: Security; me: ComMe; can: boolean; project: string; renewals?: Option[]; showContract?: boolean }) {
  const guarantee = !['retention', 'service'].includes(s.kind);
  const ends = Object.fromEntries(Object.entries(END_KINDS).filter(([k]) => (s.kind === 'service' ? k === 'completed' : k !== 'completed' && !(s.kind === 'retention' && k !== 'released'))));
  return (
    <div id={`security-${s.id}`} className={ITEM}>
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div className="min-w-0 flex-1 basis-56"><p className="font-semibold">{s.title} <span className="num font-normal text-muted">{SECURITY_KINDS[s.kind]}, {s.ref}</span></p>{showContract ? <p><Link className={LINK} href={`/contracts/${s.contract_id}#security-${s.id}`}>{s.project}</Link></p> : null}
          <p className="num text-muted">{[s.number, s.issuer, s.beneficiary ? `for ${s.beneficiary}` : null, s.owner ? `with ${s.owner}` : null].filter(Boolean).join(', ')}</p><p>{s.condition}</p>{s.review_reason ? <p className="font-semibold text-danger">{s.review_reason}</p> : null}{s.renewal ? <p className="text-muted">Renewal is followed in <Link className={LINK} href={`/renewals/${s.renewal_id}`}>{s.renewal}</Link></p> : null}{s.close_note ? <p>{s.close_note}</p> : null}<DocRef doc={s.close_document ?? s.document} files /></div>
        <div className="ml-auto flex flex-col items-end gap-1"><StateBadge kind="com_check" state={s.state} />{s.amount !== null ? <span className="num font-semibold">{money(s.amount, s.currency)}</span> : null}{s.expires_on ? <Late on={s.late}>Ends {fmtDate(s.expires_on)}</Late> : null}{s.due_on ? <Late on={s.late}>Due {fmtDate(s.due_on)}</Late> : null}</div>
      </div>
      <div className="-mx-4 mt-2 empty:hidden"><Past a={s.review?.request.state === 'open' || s.state === 'returned' ? s.review : null} all={showContract} /></div>
      <div className="mt-2 flex flex-wrap gap-2 empty:hidden">
        {s.review_reason && me.finance ? <Action size="sm" variant="primary" label="It still covers the work" operation="security.keep" base={{ security_id: s.id }} fields={[note('Why the dates are enough')]} /> : null}
        {can && ['live', 'returned'].includes(s.state) ? <Action size="sm" label={s.state === 'returned' ? 'Correct it' : 'Record new terms'} title={s.title} operation="security.save" base={{ security_id: s.id }} description="The earlier dates stay in the history. Another person checks the new ones." fields={securityFields({ project, s, renewals: renewals ?? [], owner: s.owner_id, guarantee })} /> : null}
        {can && s.state === 'live' ? <Action size="sm" label="It has ended" operation="security.close" base={{ security_id: s.id }} fields={[pick('result', 'Result', choose(ends), { required: true, defaultValue: Object.keys(ends).length === 1 ? Object.keys(ends)[0] : '' }), note('What happened'), paper('Release, return or completion paper', { project, cls: s.kind === 'retention' ? 'FILE.A13' : 'FILE.A04', required: true })]} /> : null}
      </div>
    </div>
  );
}
export function securityFields(o: { project: string; s?: Security; renewals: Option[]; owner: string; guarantee?: boolean }): FieldSpec[] {
  const { s } = o;
  return [
    ...(s ? [] : [pick('kind', 'Kind', choose(SECURITY_KINDS), { required: true })]), text('title', 'Name', s?.title, { required: true }), text('number', 'Number', s?.number, { help: 'Needed for a guarantee or insurance.' }), text('issuer', 'Bank or insurer', s?.issuer), text('beneficiary', 'In favour of', s?.beneficiary), amount('Amount', s?.currency, s?.amount, { required: false }),
    day('effective_on', 'Valid from', s?.effective_on), day('expires_on', 'Ends on', s?.expires_on, { help: 'As printed on the paper. Needed for a guarantee or insurance.' }), day('due_on', 'Next date', s?.due_on, { help: 'For retention: when it can be asked for. For a service: when it is due.' }), text('condition', 'Released or completed when', s?.condition, { type: 'textarea', required: true }), person('owner_id', 'Who follows it', o.owner),
    ...(o.renewals.length ? [pick('renewal_id', 'Followed as a renewal', o.renewals, { defaultValue: s?.renewal_id ?? '' })] : []), paper('Original paper', { project: o.project, cls: o.guarantee === false ? 'FILE.A13' : 'FILE.A04' }),
  ];
}

/** The steps of a date calculation, as the database wrote them. */
export function Calculation({ steps }: { steps: unknown }) {
  const rows = Array.isArray(steps) ? steps : [];
  return rows.length ? <ol className="num list-decimal pl-5 text-sm">{rows.map((x, i) => <li key={i}>{typeof x === 'string' ? x : Object.values(x as Record<string, unknown>).filter((y) => y !== null).join(' ')}</li>)}</ol> : null;
}
export const projectLink = (id: string, name: string) => <Link className={LINK} href={`/projects/${id}/contracts`}>{name}</Link>;
