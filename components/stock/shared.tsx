import Link from 'next/link';
import type { ReactNode } from 'react';
import { read } from '@/lib/session';
import { fmtDate, fmtDateTime, fmtNumber } from '@/lib/format';
import { BUCKETS, CASE_KINDS, COUNT_KINDS, METHODS, OUTSIDE, OWNERS, PURPOSES, REPORT_KINDS, SERVICE_KINDS, choose, unitName, type Case, type Change, type Count, type Demand, type Issue, type Move, type Service, type Supply, type Transfer, type Unit, type UnitPlace } from '@/lib/stock';
import { Action, type FieldSpec, type Option } from '@/components/action';
import { LINK, note, pick, text } from '@/components/engineering/shared';
import { RowBar } from '@/components/buying/meters';
import { Expandable } from '@/components/motion/expandable';
import { SettledList } from '@/components/motion/settled-list';
import { Empty, Row, RowLink, Section, StatTiles, StateBadge } from '@/components/ui/display';

/** Countable units take a plural; m, kg and l do not. */
const PLURAL: Record<string, string> = { piece: 'pieces', set: 'sets', box: 'boxes', roll: 'rolls', bag: 'bags', pair: 'pairs', pack: 'packs', bottle: 'bottles', can: 'cans', sheet: 'sheets', length: 'lengths', unit: 'units' };
export const qty = (n: number | null | undefined, unit?: string | null) => `${fmtNumber(n ?? 0, 4)}${unit ? ` ${Math.abs(Number(n ?? 0)) === 1 ? unit : PLURAL[unit] ?? unit}` : ''}`;
export const isId = (id: string) => /^[0-9a-f-]{36}$/i.test(id);
export const choices = (kind: string, a?: string | null) => read<Option[]>('stock_choices', { p_kind: kind, p_a: a ?? null });

/** Uploads one file and sends it as the cited paper: under the project when there is one, otherwise with the company's asset records. */
export const paper = (label: string, o: { project?: string | null; required?: boolean; help?: string; cls?: string } = {}): FieldSpec => ({
  name: 'document_file', label, type: 'files', required: o.required, help: o.help, register: { target: 'document_id', fixedClass: o.project ? o.cls ?? 'FILE.A36' : 'FILE.C06', project_id: o.project ?? null, single: true },
});
export const number = (name: string, label: string, v?: number | null, o: Partial<FieldSpec> = {}): FieldSpec => text(name, label, v, { type: 'number', required: true, ...o });
export const day = (name: string, label: string, v?: string | null, o: Partial<FieldSpec> = {}): FieldSpec => text(name, label, v, { type: 'date', ...o });

/** Rows of one kind. With `keep` a long list shows that many and folds the others; rows `first` names stay in sight. */
export function List<T>({ rows, empty, keep, first, children }: { rows: T[] | undefined; empty: string; keep?: number; first?: (x: T) => boolean; children: (x: T) => ReactNode }) {
  if (!rows?.length) return <Empty>{empty}</Empty>;
  // one row more than the limit is shown: a fold for a single row saves nothing
  if (!keep || rows.length <= keep + 1) return <>{rows.map(children)}</>;
  const pinned = first ? rows.filter(first) : [], order = [...pinned, ...rows.filter((x) => !pinned.includes(x))], n = Math.max(keep, pinned.length);
  if (order.length <= n) return <>{order.map(children)}</>;
  return <>{order.slice(0, n).map(children)}<Expandable summary={<span className="text-sm font-semibold">{order.length - n} more</span>}><div className="-mx-4 -mt-1 -mb-4 border-t border-rule sm:-mx-5">{order.slice(n).map(children)}</div></Expandable></>;
}

/** A work list on a hub. A settled row folds away; an empty list is not shown. */
export function Queue<T>({ id, title, rows, children }: { id: string; title: string; rows: T[] | null | undefined; children: (x: T, i: number) => ReactNode }) {
  return rows?.length ? <Section id={id} title={title} count={rows.length} className="mb-5"><SettledList>{rows.map(children)}</SettledList></Section> : null;
}

const Late = ({ on, children }: { on: boolean; children: ReactNode }) => <span className={on ? 'num font-semibold text-danger' : 'num text-muted'}>{children}</span>;

export function IssueRow({ x, showHolder = true }: { x: Issue; showHolder?: boolean }) {
  const due = x.extended_to ?? x.due_on;
  return <RowLink href={`/stock/issues/${x.id}`} emphasis={x.overdue || x.state === 'sent'} refText={x.ref} title={`${unitName(x)}, ${qty(x.quantity, x.unit)}`}
    meta={<>{showHolder ? <span>With {x.holder}</span> : <span>From {x.place}</span>}<span>{PURPOSES[x.purpose]}</span>{x.project ? <span>{x.project}</span> : null}</>}
    right={<><StateBadge kind="stock_issue" state={x.state} />{due && x.state !== 'cleared' ? <Late on={x.overdue}>{x.overdue ? 'Overdue since' : 'Return by'} {fmtDate(due)}</Late> : null}</>} />;
}
export function TransferRow({ x }: { x: Transfer }) {
  return <RowLink href={`/stock/transfers/${x.id}`} emphasis={x.late} refText={x.ref} title={`${x.from} to ${x.to}`} meta={<><span>{x.goods}</span><span>{x.reason}</span></>}
    right={<><StateBadge kind="stock_transfer" state={x.state} />{x.state !== 'closed' && x.state !== 'cancelled' ? <Late on={x.late}>Expected {fmtDate(x.expected_on)}</Late> : null}</>} />;
}
export function SupplyRow({ x }: { x: Supply }) {
  const t = x.totals;
  return <RowLink href={`/stock/supplies/${x.id}`} emphasis={x.late} refText={`${x.ref} · ${x.order_reference}`} title={x.item}
    meta={<><span>{x.supplier}</span><span className="num">{qty(t.arrived)} arrived, {qty(t.accepted)} accepted of {qty(t.ordered, x.unit)}</span><RowBar value={Number(t.accepted)} whole={Number(t.ordered)} tone="ok" /><span>{x.project ?? 'Company stock'}</span></>}
    right={<><StateBadge kind="stock_record" state={x.state} />{x.state === 'open' && x.expected_on && t.undelivered > 0 ? <Late on={x.late}>Expected {fmtDate(x.expected_on)}</Late> : null}</>} />;
}
export function DemandRow({ x }: { x: Demand }) {
  return <RowLink href={`/stock/requests/${x.id}`} emphasis={x.late} refText={x.ref} title={`${x.item}, ${qty(x.quantity, x.unit)}`} meta={<><span>{x.project}</span><span className="num">{qty(x.covered)} reserved{x.uncovered > 0 && x.state === 'open' ? `, ${qty(x.uncovered)} missing` : ''}</span><RowBar value={Number(x.covered)} whole={Number(x.quantity)} tone="ok" />{x.one_piece ? <span>One piece</span> : null}</>}
    right={<><StateBadge kind="stock_record" state={x.state} />{['open', 'covered'].includes(x.state) ? <Late on={x.late}>Needed {fmtDate(x.needed_on)}</Late> : null}</>} />;
}
export function CaseRow({ x }: { x: Case }) {
  const inner = { refText: `${x.ref} · ${CASE_KINDS[x.kind]}`, title: x.title, meta: <><span>With {x.owner}</span>{x.place ? <span>{x.place}</span> : null}</>, right: <><StateBadge kind="stock_record" state={x.state} />{x.state === 'open' ? <Late on={x.late}>Check by {fmtDate(x.check_on)}</Late> : null}</> };
  if (x.readable === false) return <Row>{CASE_KINDS[x.kind]}, <span className="num">{x.ref}</span></Row>;
  return <RowLink href={`/stock/cases/${x.id}`} emphasis={x.late} {...inner} />;
}
export function ServiceRow({ x }: { x: Service }) {
  const when = x.expected_on ?? x.due_on;
  if (x.readable === false) return <Row>{SERVICE_KINDS[x.kind]}, <span className="num">{x.ref}</span></Row>;
  return <RowLink href={`/stock/services/${x.id}`} emphasis={x.late} refText={`${x.ref} · ${SERVICE_KINDS[x.kind]}`} title={`${unitName(x)}: ${x.symptom}`} meta={<><span>With {x.owner}</span>{x.vendor ? <span>{x.vendor}</span> : null}</>}
    right={<><StateBadge kind="stock_service" state={x.state} />{when && ['open', 'away'].includes(x.state) ? <Late on={x.late}>{x.state === 'away' ? 'Back by' : 'Due'} {fmtDate(when)}</Late> : null}</>} />;
}
export function CountRow({ x }: { x: Count }) {
  return <RowLink href={`/stock/counts/${x.id}`} emphasis={x.late} refText={`${x.ref} · ${COUNT_KINDS[x.kind]}`} title={x.name} meta={<><span>Run by {x.owner}</span><span className="num">{x.zones.done} of {x.zones.total} zones counted</span><RowBar value={Number(x.zones.done)} whole={Number(x.zones.total)} />{x.unresolved ? <span className="font-semibold text-danger">{x.unresolved} unresolved</span> : null}</>}
    right={<><StateBadge kind="stock_record" state={x.state} />{x.state === 'open' ? <Late on={x.late}>Finish by {fmtDate(x.due_on)}</Late> : null}</>} />;
}
export function ChangeRow({ x }: { x: Change }) {
  return <RowLink href={`/stock/changes/${x.id}`} refText={`${x.ref} · ${x.kind === 'adjustment' ? 'Correction' : 'Disposal'}`} title={`${x.item}, ${x.kind === 'adjustment' && x.quantity > 0 ? '+' : ''}${qty(x.quantity, x.unit)}`} meta={<><span>{x.place}</span><span>{x.why}</span></>} right={<><StateBadge kind="stock_change" state={x.state} /><span className="num text-muted">{fmtDate(x.created_at)}</span></>} />;
}
export function UnitRow({ x, status, quantity, meta }: { x: Unit; status?: string; quantity?: number; meta?: ReactNode }) {
  return <RowLink href={`/stock/units/${x.id}`} emphasis={Boolean(x.held_by) || status === 'inspection'} refText={x.ref} title={`${unitName(x)}${quantity !== undefined ? `, ${qty(quantity, x.unit)}` : ''}`}
    meta={<>{x.bin ? <span>{x.bin}</span> : null}{x.expires_on ? <span className="num">Expires {fmtDate(x.expires_on)}</span> : null}{x.owner_kind !== 'company' ? <span className="font-semibold">Owner: {OWNERS[x.owner_kind].toLowerCase()}</span> : null}{meta}{x.held_by ? <span className="font-semibold text-danger">{x.held_by}</span> : null}</>}
    right={status ? <StateBadge kind="stock_status" state={status} /> : undefined} />;
}

/** Where a quantity is, in words. */
export function placeText(p: UnitPlace): string {
  switch (p.status) {
    case 'issued': return `With ${p.holder}`;
    case 'transit': return `On the way${p.holder ? ` to ${p.holder}` : ''}`;
    case 'repair': return `At ${p.vendor ?? 'a vendor'}`;
    case 'installed': return p.installed_at ?? `Installed${p.project ? `, ${p.project}` : ''}`;
    default: return p.place ?? '';
  }
}

export function Moves({ rows, unit = true }: { rows: Move[]; unit?: boolean }) {
  const side = (status: string, place: string | null, holder: string | null) => (OUTSIDE[status] ? OUTSIDE[status] : [holder ?? place, BUCKETS[status]?.toLowerCase()].filter(Boolean).join(', '));
  if (!rows.length) return <Empty>Nothing has moved yet.</Empty>;
  return (
    <ol className="relative before:absolute before:inset-y-5 before:left-[21px] before:w-px before:bg-rule sm:before:left-[25px]">
      {rows.map((m) => (
        <Row as="li" key={m.id} className="border-b-0 pl-11! before:absolute before:top-[17px] before:left-[17px] before:size-2.5 before:rounded-full before:border-2 before:border-brand before:bg-paper sm:pl-12! sm:before:left-[21px]">
          <p><span className="num font-semibold">{qty(m.quantity, m.unit)}</span>{unit ? <> <Link className={LINK} href={`/stock/units/${m.batch_id}`}>{unitName(m)}</Link></> : null}: {side(m.from_status, m.from_place, m.from_holder)} → {side(m.to_status, m.to_place, m.to_holder)}</p>
          <p className="text-muted"><span className="num">{fmtDateTime(m.occurred_at)}</span> · {m.actor}{m.late ? <span className="num"> · entered late, {fmtDateTime(m.posted_at)}</span> : null}{m.note ? ` · ${m.note}` : ''}</p>
        </Row>
      ))}
    </ol>
  );
}

export const sentence = (s: string) => s.charAt(0).toUpperCase() + s.slice(1);
/** Columns for a number of tiles, so that every row of them is full at every width. */
const WIDE: Record<number, string> = {
  2: 'lg:grid-cols-2', 4: 'lg:grid-cols-4', 5: 'lg:grid-cols-5', 8: 'lg:grid-cols-4', 10: 'lg:grid-cols-5', 12: 'lg:grid-cols-4',
  // four in a row, and the last row of three as wide as the rows above
  7: 'lg:grid-cols-12 lg:[&>li]:col-span-3 lg:[&>li:nth-child(n+5)]:col-span-4', 11: 'lg:grid-cols-12 lg:[&>li]:col-span-3 lg:[&>li:nth-child(n+9)]:col-span-4',
};
export const tileGrid = (n: number) => {
  if (n % 3 === 0 && n < 10) return 'max-sm:[&>li:last-child:nth-child(odd)]:col-span-2 sm:grid-cols-3';
  return WIDE[n] ? `max-lg:[&>li:last-child:nth-child(odd)]:col-span-2 sm:grid-cols-2 ${WIDE[n]}` : undefined;
};
/** Headline figures. Different units are never put in one total. */
export function Figures({ items }: { items: Array<[string, ReactNode, boolean?]> }) {
  return <StatTiles className={tileGrid(items.length)} items={items.map(([label, value, bad]) => ({ label: sentence(label), value, tone: bad ? 'danger' : undefined }))} />;
}

const lateNote = (rows: unknown[]) => {
  const n = rows.filter((x) => { const r = x as { late?: unknown; overdue?: unknown }; return r.late === true || r.overdue === true; }).length;
  return n ? `${n} late` : undefined;
};
/** What waits, at a glance. Each figure leads to its list further down the page. */
export function Waiting({ items }: { items: Array<[id: string, label: string, rows: unknown[] | null | undefined, late?: boolean]> }) {
  const shown = items.filter(([, , rows]) => rows?.length);
  return shown.length > 1 ? <StatTiles label="What waits" className={tileGrid(shown.length)} items={shown.map(([id, label, rows, late]) => ({ label, value: rows!.length, note: late ? undefined : lateNote(rows!), href: `#${id}`, tone: late || lateNote(rows!) ? 'danger' : undefined }))} /> : null;
}

export function ReportProblem({ batchId, locationId, places, variant, size }: { batchId: string; locationId?: string | null; places: Option[]; variant?: 'primary'; size?: 'sm' }) {
  return <Action label="Report a problem" variant={variant} size={size} operation="case.open" base={{ batch_id: batchId, location_id: locationId ?? undefined }} description="Say what you saw. This changes no quantity. A person looks into it." fields={[
    pick('kind', 'What is wrong', choose(REPORT_KINDS), { required: true }), { ...pick('seen_at_id', 'Where you saw it', places), showIf: { field: 'kind', equals: 'wrong_place' }, required: true }, text('quantity', 'How many', '', { type: 'number' }), note('What you saw'),
  ]} />;
}

export function issueFields(o: { quantity: number; unit: string; today: string; projects: Option[]; holders: Option[]; batches?: Option[]; fixedProject?: string | null; services?: Option[]; purposes?: string[] }): FieldSpec[] {
  const kinds = choose(PURPOSES).filter((p) => (o.purposes ?? ['installation', 'consumption', 'loan', ...(o.services?.length ? ['spares'] : [])]).includes(p.value));
  return [
    ...(o.batches ? [pick('batch_id', 'Which goods', o.batches, { required: true, defaultValue: o.batches.length === 1 ? o.batches[0].value : '' })] : []),
    number('quantity', `Quantity (${o.unit})`, o.quantity), pick('holder_id', 'Who receives it', o.holders, { required: true }), pick('purpose', 'Purpose', kinds, { required: true }),
    { ...day('due_on', 'Return by', '', { required: true }), showIf: { field: 'purpose', equals: 'loan' } },
    ...(o.fixedProject ? [] : [pick('project_id', 'Project', o.projects, { help: 'Needed when it is for a project.' })]),
    ...(o.services?.length ? [{ ...pick('service_id', 'Repair it is for', o.services, { required: true }), showIf: { field: 'purpose', equals: 'spares' } }] : []),
    text('condition', 'Condition when it leaves', ''), { name: 'accurate_work', label: 'It will be used for measurements that must be exact', type: 'checkbox', help: 'Then a valid calibration is needed.' },
    { name: 'occurred_at', label: 'When it left', type: 'datetime', help: 'Leave empty for now. A date more than a day back needs the original record.' }, paper('Original record', { project: o.fixedProject }), note('Note', false),
  ];
}

export const methodOptions = choose(METHODS);
