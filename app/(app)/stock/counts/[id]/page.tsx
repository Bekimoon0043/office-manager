import Link from 'next/link';
import { notFound } from 'next/navigation';
import { projectOptions } from '@/lib/data';
import { fmtDate, fmtDateTime } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { BUCKETS, CONDITIONS, COUNT_KINDS, OWNERS, choose, type CountDetail, type CountLine } from '@/lib/stock';
import { Action, type FieldSpec, type Option } from '@/components/action';
import { GateList, History } from '@/components/decision';
import { DocRef, LINK, note, pick, text } from '@/components/engineering/shared';
import { ChangeRow, choices, day, Figures, isId, List, number, paper, qty, UnitRow } from '@/components/stock/shared';
import { Badge, Empty, Facts, Notice, PageHeader, Row, Section, Split, StateBadge } from '@/components/ui/display';
import { StepPanel } from '@/components/buying/steps';
import { Meters } from '@/components/buying/meters';

export const metadata = { title: 'Stock count' };

export default async function CountPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = isId(id) ? await read<CountDetail | null>('get_stock_count', { p_id: id }) : null;
  if (!d) notFound();
  const { count: c, can, zones, lines, review } = d;
  const open = c.state === 'open'; const opening = c.kind === 'opening';
  const mine = zones.filter((z) => z.mine && z.state === 'assigned');
  const none: Option[] = [];
  const [places, counters, items, units, people, projects] = await Promise.all([can.run ? choices('places') : none, can.run ? choices('counters') : none, open && (mine.length || can.identify) ? choices('items') : none, open && !opening && mine.length ? choices('countable') : none, open ? choices('people') : none, open && opening ? projectOptions() : []]);
  const left = zones.filter((z) => z.state === 'assigned').length;
  const ready = lines.some((l) => l.state === 'open');
  const step = !open ? 'This count is closed.' : mine.length ? 'Count your zone. Enter what you see, not what you expect.' : !zones.length ? 'Divide the places into zones and name a counter for each.' : left ? `${left} of ${zones.length} zones still to be counted.` : opening && ready ? 'All zones are counted. Settle the questions, then submit the lines.' : lines.some((l) => l.state === 'open' && l.difference) ? 'Count each difference a second time, then submit the correction.' : 'Everything is settled. Close the count.';
  const phase = !zones.length ? 'zones' : left ? 'wait' : opening && ready ? (can.submit && lines.every((l) => l.state !== 'open' || !l.conflict) ? 'submit' : 'lines') : lines.some((l) => l.state === 'open' && l.difference) ? 'lines' : 'close';
  const cond = pick('condition', 'Condition', choose(CONDITIONS), { required: true });
  const common: FieldSpec[] = [{ name: 'observed_at', label: 'When you counted it', type: 'datetime', help: 'Leave empty for now.' }, text('bin', 'Shelf or bin', ''), { name: 'confirm_zero', label: 'I looked and found none', type: 'checkbox', help: 'Only when the quantity is zero.' }, paper('Photo'), note('Note', false, 'note', 'Needed when it is damaged or limited.')];
  const lineFields = (): FieldSpec[] => (opening ? [
    pick('item_id', 'Item', items, { help: 'Empty when it is not in the list. Then describe it.' }), text('description', 'Description', ''), number('quantity', 'Quantity you counted'), text('serial', 'Serial number', '', { help: 'From the nameplate.' }), text('no_serial_reason', 'Why there is no serial number', ''), text('lot_no', 'Lot number', ''), day('expires_on', 'Expires on'), cond,
    pick('owner_kind', 'Who owns it', choose(OWNERS), { required: true, defaultValue: 'company', help: 'Choose Not known when nobody can prove it.' }), text('owner_name', 'Name of the owner', '', { help: 'Needed when it is not the company.' }), pick('for_project_id', 'Only for project', projects), pick('holder_id', 'Who has it now', people, { help: 'When a person holds it.' }), ...common,
  ] : [pick('batch_id', 'Which unit or lot', units, { help: 'Empty when it is not in the list.' }), pick('item_id', 'Or the item', items), text('description', 'Or a description', ''), text('serial', 'Serial number', ''), text('no_serial_reason', 'Why there is no serial number', ''), number('quantity', 'Quantity you counted'), cond, ...common]);

  const Line = ({ l }: { l: CountLine }) => {
    const settled = l.state === 'posted' || l.state === 'excluded'; const base = { line_id: l.id };
    const short = (l.difference ?? 0) < 0;
    return (
      <div className={`border-b border-rule px-4 py-3 text-sm ${l.conflict && !settled ? 'bg-danger-soft' : ''}`}>
        <div className="flex flex-wrap items-center justify-between gap-2"><p><span className="font-semibold">{l.item ?? l.description}</span>{l.serial ? <span className="num"> {l.serial}</span> : null} <span className="num font-semibold">{qty(l.quantity, l.unit)}</span></p><StateBadge kind="stock_line" state={l.state} /></div>
        <p className="text-muted"><span className="num">{l.ref}</span> · {l.place}, {l.zone}{l.bin ? `, ${l.bin}` : ''} · {CONDITIONS[l.condition]} · {l.counted_by_name}, <span className="num">{fmtDateTime(l.observed_at)}</span></p>
        <p>{[!l.item_id ? 'Not matched to an item' : null, l.owner_kind !== 'company' ? `Owner: ${l.owner_name ?? OWNERS[l.owner_kind].toLowerCase()}` : null, l.holder ? `With ${l.holder}` : null, l.no_serial_reason ? `No serial number: ${l.no_serial_reason}` : null, l.note].filter(Boolean).join(' · ')}</p>
        {l.conflict && !settled ? <p className="font-semibold text-danger">{l.conflict}</p> : null}
        {l.recount !== null ? <p>Second count <span className="num font-semibold">{qty(l.recount, l.unit)}</span> by {l.recount_by_name}: {l.recount_note}</p> : null}
        {opening && l.movements.length ? <p className="num">As of the cutoff: <span className="font-semibold">{qty(l.at_cutoff, l.unit)}</span>. {l.movements.map((m) => `${qty(m.quantity)} ${m.direction === 'out' ? 'left' : 'came in'} ${fmtDateTime(m.moved_at)}${m.holder ? `, ${m.holder}` : ''}: ${m.note}`).join('; ')}</p> : null}
        {!opening && l.expected !== null ? <p className="num">Records say {qty(l.expected, l.unit)}. {l.difference ? <span className="font-semibold text-danger">Difference {l.difference > 0 ? '+' : ''}{qty(l.difference)}</span> : l.difference === 0 ? 'They agree.' : null}</p> : null}
        {l.state === 'excluded' ? <p>Set aside: {l.exclude_reason}. {l.follow_up} follows up by <span className="num">{fmtDate(l.review_on)}</span>.</p> : null}
        {l.document ? <DocRef doc={l.document} files /> : null}
        {l.adjustment ? <div className="mt-2 border-t border-rule"><ChangeRow x={l.adjustment} /></div> : null}
        {open && l.state === 'open' ? <div className="mt-2 flex flex-wrap gap-2 empty:hidden">
          {can.identify && !l.item_id ? <Action label="Match to an item" size="sm" variant="primary" operation="count.identify" base={base} fields={[pick('item_id', 'Item', items, { required: true }), text('serial', 'Serial number', l.serial), text('no_serial_reason', 'Why there is no serial number', '')]} /> : null}
          {opening && (can.run || zones.some((z) => z.id === l.zone_id && z.mine)) ? <Action label="Add a movement during the count" size="sm" operation="count.moved" base={base} description="For goods that moved between the cutoff and the moment they were counted. They are added back, then recorded as a movement." fields={[pick('direction', 'Direction', [{ value: 'out', label: 'It left before I counted' }, { value: 'in', label: 'It came in before I counted' }], { required: true }), number('quantity', 'Quantity'), text('moved_at', 'When', '', { type: 'datetime', required: true }), pick('holder_id', 'Who took it', people), pick('project_id', 'For project', projects), note('What happened')]} /> : null}
          {can.recount && !d.blind && (l.difference !== 0 || opening) && l.recount === null ? <Action label="Second count" size="sm" variant={l.difference ? 'primary' : 'secondary'} operation="count.recount" base={base} description="By someone who did not make the first count. The first number stays." fields={[number('quantity', 'Quantity you counted'), note('Where you looked')]} /> : null}
          {!opening && l.can_adjust && l.recount !== null && l.difference ? <Action label="Submit the correction" size="sm" variant="primary" operation="adjust.submit" base={base} redirectTo="/stock/changes/{adjustment_id}" description="First look for a movement that was never recorded. A reviewer and finance decide on what is left." fields={[...(short ? [pick('bucket', 'Which balance is short', l.buckets.filter((b) => ['accepted', 'inspection', 'quarantine', 'rejected'].includes(b)).map((b) => ({ value: b, label: BUCKETS[b] })), { required: true, defaultValue: l.buckets.length === 1 ? l.buckets[0] : 'accepted' })] : []), note('Cause', true, 'cause'), note('What prevents it next time', true, 'corrective'), paper('Evidence', { required: true })]} /> : null}
          {can.set_aside ? <Action label="Set aside" size="sm" operation="count.exclude" base={base} description="The observation stays on the record with a person and a date." fields={[note('Reason', true, 'reason'), pick('follow_up_id', 'Who follows up', people, { required: true }), day('review_on', 'By', '', { required: true })]} /> : null}
        </div> : null}
      </div>
    );
  };

  return (
    <>
      <div>
        <PageHeader back={{ href: '/stock?view=counts', label: 'Counts' }} kicker={<><span className="num">{c.ref}</span> · {COUNT_KINDS[c.kind]}</>} title={c.name} state={<><StateBadge kind="stock_record" state={c.state} />{c.late ? <Badge tone="danger">Late</Badge> : null}</>} />
        {d.blind ? <Notice title="You are counting">The recorded quantities are hidden until your zones are finished, so that your count is independent.</Notice> : null}
      </div>
      <StepPanel text={step} reviews={[review]} decide="Check the counted lines and decide." wait="The opening quantities wait for their decision." idle={!open} holder={!mine.length && open ? c.owner : null}
        mine={mine.length > 0 || (can.run && !left && review?.request.state !== 'open')} to={open && (mine.length ? { href: '#zones', label: 'Go to your zone' } : phase === 'lines' && { href: '#lines', label: 'Go to the counted lines' })}>
        {can.run && open ? <Action label="Add a zone" variant={zones.length ? 'secondary' : 'primary'} operation="count.zone" base={{ count_id: c.id }} fields={[pick('location_id', 'Place', places, { required: true }), text('name', 'Zone', '', { required: true, help: 'For example a shelf or a container.' }), pick('counter_id', 'Who counts it', counters, { required: true })]} /> : null}
        {can.submit && ready && !left && review?.request.state !== 'open' ? <Action label="Submit the opening quantities" variant={phase === 'submit' ? 'primary' : 'secondary'} operation="count.submit" base={{ count_id: c.id }} confirm="A reviewer checks the goods and accounts checks the owners. Lines with open questions stay behind." /> : null}
        {can.run && zones.length > 0 && !left ? <Action label="Close the count" variant={phase === 'close' ? 'primary' : 'secondary'} operation="count.close" base={{ count_id: c.id }} fields={[note('Note', c.zones.inaccessible > 0, 'note', c.zones.inaccessible ? 'Say what happens with the zones nobody could reach.' : undefined)]} /> : null}
      </StepPanel>
      <Figures items={[['zones counted', `${c.zones.done} of ${c.zones.total}`], ['could not be reached', c.zones.inaccessible, c.zones.inaccessible > 0], ['lines', lines.length], ['unresolved', c.unresolved, c.unresolved > 0]]} />
      <Split side={<>
        <Section title="Details" className="mb-5"><Facts items={[['Quantities as of', fmtDateTime(c.cutoff_at)], ['Finish by', fmtDate(c.due_on)], ['Run by', c.owner], ['Checked by', c.reviewer], ['Closing note', c.close_note]]} /></Section>
        <Section title="History" count={d.history.length}><History events={d.history} /></Section>
      </>}>
        {review ? <Section id="decision" title={review.request.state === 'open' ? 'To decide' : 'Last decision'} className="mb-5"><GateList approval={review} /></Section> : null}
        <Section id="zones" title="Zones" count={zones.length} className="mb-5"><Meters whole={c.zones.total} items={[{ label: 'Zones counted', value: c.zones.done, text: `${c.zones.done} of ${c.zones.total}`, tone: 'ok' }]} /><List rows={zones} empty="No zone yet.">{(z) => (
          <Row key={z.id} emphasis={z.mine && z.state === 'assigned'}>
            <div className="flex flex-wrap items-center justify-between gap-2"><p><Link className={LINK} href={`/stock/places/${z.location_id}`}>{z.place}</Link>, <span className="font-semibold">{z.name}</span></p><StateBadge kind="stock_zone" state={z.state} /></div>
            <p className="text-muted">{z.counter} · <span className="num">{z.lines} {z.lines === 1 ? 'line' : 'lines'}</span>{z.note ? ` · ${z.note}` : ''}</p>
            {open && z.mine && z.state === 'assigned' ? <div className="mt-2 flex flex-wrap gap-2 empty:hidden">
              <Action label="Record what you see" variant="primary" size="sm" operation="count.line" base={{ zone_id: z.id }} description="One entry for each item. Each unit with a serial number gets its own entry." fields={lineFields()} />
              <Action label="Finish this zone" size="sm" operation="count.declare" base={{ zone_id: z.id }} fields={[pick('state', 'Result', [{ value: 'counted', label: 'I counted everything here' }, { value: 'empty', label: 'I looked and it is empty' }, { value: 'inaccessible', label: 'I could not get in' }], { required: true }), note('Note', false, 'note', 'Needed when you could not get in.')]} />
            </div> : null}
          </Row>
        )}</List></Section>
        <Section id="lines" title="Counted lines" count={lines.length} className="mb-5">{lines.length ? lines.map((l) => <Line key={l.id} l={l} />) : <Empty>Nothing has been counted yet.</Empty>}</Section>
        {d.not_counted.length ? <Section title="On record but not counted" count={d.not_counted.length} className="mb-5">{d.not_counted.map((u) => <UnitRow key={`${u.id}${u.place}`} x={u} meta={<span>{u.place}</span>} />)}<p className="px-4 py-3 text-sm text-muted">Not counted does not mean missing. Look for each one before the count is closed.</p></Section> : null}
      </Split>
    </>
  );
}
