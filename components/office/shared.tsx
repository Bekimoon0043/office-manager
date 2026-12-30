import Link from 'next/link';
import type { ReactNode } from 'react';
import { fmtDate, fmtDateTime, fmtNumber } from '@/lib/format';
import { subjectHref } from '@/lib/labels';
import { DUTY_KINDS, KINDS, PARTS, PLANS, type Balance, type Brief, type Next, type OfficeCase, type Track } from '@/lib/office';
import { Action } from '@/components/action';
import { ITEM, person } from '@/components/contracts/shared';
import { LINK, note, pick } from '@/components/engineering/shared';
import { file } from '@/components/office/fields';
import { Badge, Empty, Row, RowLink, Section, StateBadge } from '@/components/ui/display';
import { Meters } from '@/components/buying/meters';

const Due = ({ at, late }: { at: string | null; late: boolean }) => (at ? <span className={late ? 'num font-semibold text-danger' : 'num text-muted'}>Due {fmtDate(at)}</span> : null);
export function CaseRow({ x, extra }: { x: Brief; extra?: ReactNode }) {
  return <RowLink href={`/office/cases/${x.id}`} emphasis={x.overdue} refText={`${x.ref} · ${KINDS[x.kind]}`} title={x.title} meta={<><span className="text-ink">{x.step}</span>{x.owner && !x.closed_at ? <span>With {x.owner}</span> : null}{extra}</>}
    right={<><StateBadge kind="office" state={x.state} />{x.closed_at ? <span className="num text-muted">{fmtDate(x.closed_at)}</span> : <Due at={x.due_at} late={x.overdue} />}</>} />;
}
export function NextRow({ n }: { n: Next }) {
  const late = Boolean(n.due_at && Date.parse(n.due_at) < Date.now());
  return <RowLink href={subjectHref(n.type, n.id)} emphasis refText={n.ref} title={n.title} meta={<span className="font-semibold text-ink">{n.action}</span>} right={<>{late ? <Badge tone="danger">Overdue</Badge> : null}<Due at={n.due_at} late={late} /></>} />;
}
export const span = (a: string, b: string | null, part?: string | null) => `${fmtDate(a)}${b && b !== a ? ` to ${fmtDate(b)}` : b ? '' : ', last day not known'}${part && part !== 'full' ? `, ${PARTS[part]?.toLowerCase()}` : ''}`;
export const amountOf = (n: number, unit: string) => `${fmtNumber(n)} ${Number(n) === 1 ? unit : `${unit}s`}`;

export function Balances({ rows }: { rows: Balance[] }) {
  if (!rows.length) return <Empty>No leave with a balance is set up yet.</Empty>;
  return <>{rows.map((b) => (
    <div key={b.type_id} className={`${ITEM} flex flex-wrap items-baseline justify-between gap-2`}>
      <span className="font-semibold">{b.name}</span>
      {b.known ? <span className="num"><strong>{amountOf(b.available, b.unit)} left</strong><span className="text-muted"> · {fmtNumber(b.entitled)} in all, {fmtNumber(b.used)} taken, {fmtNumber(b.reserved)} approved ahead</span></span> : <span className="text-muted">Management has not recorded the opening balance</span>}
      {b.known && Number(b.entitled) > 0 ? <Meters className="w-full border-0 px-0 py-0 sm:px-0" whole={Number(b.entitled)} items={[{ label: 'Taken or approved ahead', value: Number(b.used) + Number(b.reserved), text: `${fmtNumber(Number(b.used) + Number(b.reserved))} of ${amountOf(b.entitled, b.unit)}` }]} /> : null}
    </div>))}</>;
}

const MOVABLE = ['task', 'case', 'process'];
const NO_STAND_IN = ['decision', 'place', 'asset', 'asset_case', 'advance', 'claim'];
/** Every open duty of the person, with what happens to it. A decision right never moves with the work. */
export function Covers({ c, can }: { c: OfficeCase; can: boolean }) {
  const rows = c.covers ?? [], leaves = c.kind === 'departure';
  return (
    <Section title={leaves || c.kind === 'transfer' ? 'Open duties to hand over' : 'Duties during the absence'} count={rows.length} className="mb-5">
      {rows.length ? rows.map((x) => {
        const href = x.readable ? subjectHref(x.href_type, x.subject_id) : null, open = !x.settled && x.relevant;
        // the rest changes hands on its own record, and this list follows
        const plans = [...(MOVABLE.includes(x.kind) ? [{ value: 'move', label: 'Give it to somebody else' }] : []), ...(NO_STAND_IN.includes(x.kind) || (leaves && x.kind !== 'original') ? [] : [{ value: 'stand_in', label: leaves ? 'Somebody takes over the follow-up' : 'Somebody stands in, the owner stays' }]), ...(leaves ? [] : [{ value: 'waits', label: c.kind === 'transfer' ? 'Stays with this person' : 'It can wait' }])];
        return (
          <Row key={`${x.kind}${x.subject_id}`} emphasis={open}>
            <div className="flex flex-wrap items-start justify-between gap-2">
              <div className="min-w-0"><p className="num text-muted">{DUTY_KINDS[x.kind] ?? x.kind}{x.ref ? ` · ${x.ref}` : ''}{x.due_at ? ` · due ${fmtDate(x.due_at)}` : ''}</p>
                <p className="font-semibold">{href ? <Link className={LINK} href={href}>{x.title}</Link> : x.title}</p>
                {x.plan ? <p>{x.plan === 'waits' && c.kind === 'transfer' ? 'Stays with this person' : PLANS[x.plan]}{x.person && x.plan !== 'waits' ? ` ${x.person}` : ''}{x.plan === 'stand_in' ? (x.declined_note ? `, declined: ${x.declined_note}` : x.accepted_at ? ', accepted' : ', no answer yet') : ''}{x.note ? `. ${x.note}` : ''}</p> : null}</div>
              {x.settled ? <Badge tone="ok">{x.held ? 'Covered' : 'Handed over'}</Badge> : x.relevant ? <Badge tone="warn">Open</Badge> : <Badge>Due later</Badge>}
            </div>
            {can && x.held && !c.closed_at && !['returned', 'refused'].includes(c.state) ? (plans.length ? <div className="mt-2"><Action size="sm" label={x.plan ? 'Change the plan' : 'Decide'} title={x.title} operation="cover.plan" base={{ case_id: c.id, kind: x.kind, subject_id: x.subject_id }} fields={[pick('plan', 'What happens', plans, { required: true, defaultValue: plans.length === 1 ? plans[0].value : '' }), person('person_id', 'Who', '', { required: false, help: 'Not needed when it waits.', excludePersonIds: c.person_id ? [c.person_id] : [] }), note('What this person must know', true, 'note')]} /></div>
              : <p className="mt-1 text-muted">{x.kind === 'decision' ? 'Management appoints another authority under “Who decides”. Work cover never carries a decision right.' : ['asset', 'asset_case', 'advance', 'claim'].includes(x.kind) ? 'This ends when it is returned or settled.' : 'Name another person on the record itself. This list follows.'}</p>) : null}
          </Row>);
      }) : <Empty>Nothing open is in the name of this person.</Empty>}
    </Section>
  );
}
/** `own`: the checks that wait for the reader. Others the reader may confirm too stay possible, without calling for it. */
export function Tracks({ c, own }: { c: OfficeCase; own: string[] }) {
  if (!c.tracks?.length) return null;
  return (
    <Section title="Checks" count={c.tracks.length} className="mb-5"><Meters whole={c.tracks.length} items={[{ label: 'Checks finished', value: c.tracks.filter((t) => t.state !== 'open').length, text: `${c.tracks.filter((t) => t.state !== 'open').length} of ${c.tracks.length}`, tone: 'ok' }]} />{c.tracks.map((t: Track) => (
      <Row key={t.id} emphasis={own.includes(t.id)}>
        <div className="flex flex-wrap items-center justify-between gap-2"><p className="font-semibold">{t.title}</p><Badge tone={t.state === 'open' ? 'warn' : 'ok'}>{t.state === 'open' ? 'Open' : t.state === 'done' ? 'Done' : 'Not needed'}</Badge></div>
        <p className="text-muted">{t.state === 'open' ? `With ${t.waiting_on ?? 'nobody'}` : `${t.by}, ${fmtDateTime(t.at)}. ${t.note ?? ''}`}</p>
        {t.blockers.length ? <ul className="mt-1 list-disc pl-5">{t.blockers.map((b, i) => <li key={i}>{b.ref ? <span className="num">{b.ref} </span> : null}{b.title}</li>)}</ul> : null}
        {t.mine && !c.closed_at && c.state === 'open' ? <div className="mt-2 flex flex-wrap gap-2">
          {t.state === 'open' ? <Action size="sm" variant={t.blockers.length || !own.includes(t.id) ? 'secondary' : 'primary'} label="Confirm" title={t.title} operation="office.track" base={{ track_id: t.id }} disabledReason={t.blockers.length ? 'Settle the items listed here first.' : null} fields={[note('What you checked', true, 'note'), file('Proof')]} /> : null}
          {t.state === 'open' && ['equipment', 'access', 'first_plan'].includes(t.code) && c.kind === 'onboarding' ? <Action size="sm" label="Not needed" title={t.title} operation="office.track" base={{ track_id: t.id, state: 'not_needed' }} fields={[note('Why', true, 'note')]} /> : null}
          {t.state !== 'open' ? <Action size="sm" variant="quiet" label="Open again" title={t.title} operation="office.track" base={{ track_id: t.id, state: 'open' }} fields={[note('What changed', true, 'note')]} /> : null}
        </div> : null}
      </Row>))}</Section>
  );
}
