import type { Metadata } from 'next';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDate, fmtDateTime, fmtNumber } from '@/lib/format';
import { subjectHref } from '@/lib/labels';
import { read } from '@/lib/core/queries';
import { CONTENT, TARGETS, type FieldKind, type ImportPage, type ImportRow } from '@/lib/rollout';
import { Action, type FieldSpec } from '@/components/action';
import { check, person } from '@/components/contracts/shared';
import { History } from '@/components/decision';
import { DocRef, LINK, note, pick, text } from '@/components/engineering/shared';
import { isId } from '@/components/stock/shared';
import { count } from '@/components/rollout/parts';
import { Badge, Empty, Facts, FilterChips, NextStep, Notice, PageHeader, Row, Section, Split, StateBadge, StatTiles } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Import' };
const STATES = [['held', 'Held'], ['ready', 'Ready'], ['same', 'Already here'], ['omitted', 'Left out'], ['loaded', 'Loaded'], ['new', 'Not checked']] as const;
const WORDS: Record<string, string> = { manufacturer: 'Manufacturer', intermediary: 'Intermediary', trader: 'Trader', service: 'Service', authority: 'Authority', potential: 'Potential client project', direct: 'Existing client agreement', internal: 'Internal', quantity: 'Quantity', lot: 'Lot', reel: 'Reel', serial: 'Serial number' };
const word = (s: string) => WORDS[s] ?? s.charAt(0).toUpperCase() + s.slice(1);

export default async function ImportPageView({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ show?: string; page?: string }> }) {
  const [{ id }, sp] = await Promise.all([params, searchParams]);
  const show = STATES.find(([k]) => k === sp.show)?.[0] ?? null, page = Math.min(100, Math.max(1, Math.trunc(Number(sp.page)) || 1));
  const d = isId(id) ? await read<ImportPage | null>('get_import', { p_id: id, p_state: show, p_page: page }) : null;
  if (!d) notFound();
  const { load: l, counts: c, can, release: r } = d, base = { load_id: l.id }, mapped = l.target === 'linked' || Object.keys(l.mapping).length > 0, clean = d.tries.filter((t) => t.counts).length, held = c.held + c.new, pages = Math.ceil(d.matching / 50), at = (o: { show?: string | null; page?: number }) => `/rollout/imports/${l.id}?${new URLSearchParams({ ...((o.show ?? null) ? { show: o.show! } : {}), ...(o.page && o.page > 1 ? { page: String(o.page) } : {}) })}`;
  const names = d.aliases.filter((a) => a.can_decide).length, step = l.state === 'loaded' ? `Loaded on ${fmtDateTime(l.loaded_at)} by ${l.loader}.` : l.state === 'cancelled' ? `Stopped. ${l.cancel_note ?? ''}` : l.state === 'signed' ? 'Load the records.' : !mapped ? 'Say what each column means.' : names ? `Confirm ${count(names, 'name')}.` : can.sign && !d.blocks.length ? 'Compare the import with its source, then sign it.' : held ? `Settle ${count(held, 'held row')}.` : d.blocks.length ? d.blocks[0] : 'The reviewer compares and signs.';
  const canMap = can.work, mapFields: FieldSpec[] = d.fields.map((f) => pick(f.key, f.label, l.columns.map((x) => ({ value: x, label: x })), { required: f.required, into: 'mapping', defaultValue: l.mapping[f.key] ?? l.columns.find((x) => x.toLowerCase() === f.label.toLowerCase()) ?? '', help: f.kind === 'date' ? 'Gregorian dates, like 2027-03-31 or 31/03/2027.' : f.choices ? `One of: ${f.choices.join(', ')}.` : undefined }));
  return (
    <>
      <PageHeader back={{ href: `/rollout/${r.id}?view=records`, label: r.title }} kicker={<><span className="num">{l.ref}</span> · {TARGETS[l.target]}</>} title={`${l.batch}: ${l.source_system}`} state={<><StateBadge kind="ro_load" state={l.state} /></>} />
      <NextStep text={step} idle={['loaded', 'cancelled'].includes(l.state)} mine={names > 0 || (can.sign ? !d.blocks.length : can.work)} holder={['loaded', 'cancelled'].includes(l.state) ? null : l.state === 'signed' ? l.creator : !d.blocks.length ? l.reviewer : l.creator}>
        {canMap && !mapped ? <Action label="Explain the columns" variant="primary" operation="rollout.map" base={base} fields={mapFields} /> : null}
        {can.rehearse && mapped ? <Action label="Rehearse the load" variant={held ? 'secondary' : 'primary'} operation="rollout.rehearse" base={base} confirm="Every ready row is loaded for real and then taken back. Nothing stays. Only a person who may add these records by hand can do this." /> : null}
        {can.load ? <Action label="Load for good" variant="primary" operation="rollout.load" base={base} description={`${count(c.ready, 'record')} will be added. If one is refused, none is added. Only a person who may add these records by hand can do this.`} fields={[text('restore_point', 'Backup to return to', '', { required: true, help: 'Name and time of the backup taken just before.' })]} /> : null}
        {can.sign ? <><Action label="Sign" variant="primary" operation="rollout.sign" base={{ ...base, accept: true }} disabledReason={d.blocks[0] ?? null} description="Compare with the source itself, not with this page." fields={[check('parents', 'Every record hangs on the right project, supplier, item or person'), check('access', 'Nobody sees more than in the source'), check('left_out', 'The rows left out are right to leave out'), note('What you compared')]} /><Action label="Send back" operation="rollout.sign" base={{ ...base, accept: false }} fields={[note('What is wrong')]} /></> : null}
        {canMap && mapped ? <Action label="Change the columns" operation="rollout.map" base={base} description="Rows are checked again. Earlier rehearsals no longer count." fields={mapFields} /> : null}
        {can.work ? <Action label="Explain a name" operation="rollout.alias" base={base} title="What does this name mean?" description="A second person confirms it. It then counts for every import of this register." fields={[text('value', 'Name in the file', '', { required: true }), pick('kind', 'It is', [{ value: 'person', label: 'A person' }, { value: 'division', label: 'A division' }, { value: 'record', label: 'A record with a number' }], { required: true }), person('person_id', 'Person', '', { showIf: { field: 'kind', equals: 'person' } }), { name: 'division_id', label: 'Division', type: 'division', required: true, showIf: { field: 'kind', equals: 'division' } }, text('ref', 'Number of the record', '', { required: true, showIf: { field: 'kind', equals: 'record' } })]} /> : null}
        {can.stop ? <Action label="Stop this import" variant="quiet" operation="rollout.stop_import" base={base} fields={[note('Reason', true, 'reason')]} /> : null}
      </NextStep>
      <StatTiles items={[{ label: 'Rows in the source', value: c.rows }, l.state === 'loaded' ? { label: 'Loaded', value: c.loaded, tone: 'ok' } : { label: 'Ready', value: c.ready }, { label: 'Already here', value: c.same }, { label: 'Left out', value: c.omitted }, { label: 'Held', value: held, tone: held ? 'danger' : undefined, href: held ? at({ show: c.held ? 'held' : 'new' }) : undefined }]} />
      <Split sideLabel="The source" side={<>
        {l.state === 'staging' && d.blocks.length ? <Section title="Before it can be signed"><ul className="list-disc space-y-1 py-3 pr-4 pl-9 text-sm">{d.blocks.map((b) => <li key={b}>{b}</li>)}</ul></Section> : null}
        <Section title="The source"><Facts items={[['Register', l.source_system], ['Part', CONTENT[l.content]], ['Kept at', l.location], ['Copy', l.document ? <DocRef key="d" doc={l.document} /> : null], ['Taken', <span key="t" className="num">{fmtDateTime(l.extracted_at)}</span>], ['Up to', <span key="c" className="num">{fmtDateTime(l.cutoff_at)}</span>], ['Last entry', l.last_event], ['Records from', l.period_from ? <span key="f" className="num">{fmtDate(l.period_from)} to {l.period_until ? fmtDate(l.period_until) : 'the cutoff'}</span> : null], ['Number column', l.key_column], ['Fingerprint', <span key="m" className="num">{l.mark.slice(0, 12)}</span>], ['Kept by', l.custodian], ['Owner', l.owner], ['Prepared by', l.creator], ['Reviewer', l.reviewer], ['Signed', l.signed_at ? `${fmtDateTime(l.signed_at)}: ${l.sign_note}` : null], ['Backup before', l.restore_point]]} /></Section>
        {d.totals.length ? <Section title="Control totals">{d.totals.map((t, i) => <Row key={i}><p className="font-semibold">{t.label || t.column}{t.by ? `, ${t.by} ${t.value}` : ''}</p><p className="num">File {fmtNumber(t.actual, 4)}, source {fmtNumber(t.expected, 4)}</p>{t.ok ? <Badge tone="ok">Equal</Badge> : <Badge tone="danger">{t.unreadable ? `${t.unreadable} not readable` : 'Different'}</Badge>}</Row>)}</Section> : null}
        <Section title="Rehearsals" count={d.tries.length}>{d.tries.length ? d.tries.map((t) => <Row key={t.id}><p className="num font-semibold">{fmtDateTime(t.at)}</p><p>{t.made} worked, {t.failed} refused, {t.held} held. <span className="num">{t.ms < 1000 ? 'Under a second' : `${fmtNumber(t.ms / 1000)} seconds`}</span>{t.slowest_line && t.slowest_ms > 1000 ? `, slowest line ${t.slowest_line}` : ''}</p><p className="text-muted">{t.by}. {t.counts ? 'Counts' : 'No longer counts'}</p></Row>) : <Empty>None yet.</Empty>}<p className="px-4 py-2 text-sm text-muted sm:px-5"><span className="num">{Math.min(clean, d.need)} of {d.need}</span> clean rehearsals since the last change</p></Section>
        {d.history.length ? <Section title="History"><History events={d.history} /></Section> : null}
      </>}>
        {d.aliases.length ? <Section title="Names" count={d.aliases.length}>{d.aliases.map((a) => <Row key={a.id} emphasis={a.can_decide}><div className="flex flex-wrap items-center justify-between gap-3"><p>&ldquo;{a.value}&rdquo; is <strong>{a.label}</strong></p><Badge tone={a.state === 'confirmed' ? 'ok' : a.state === 'proposed' ? 'warn' : 'neutral'}>{a.state === 'confirmed' ? 'Confirmed' : a.state === 'proposed' ? 'To confirm' : 'Refused'}</Badge></div><p className="text-muted">{a.by}{a.decided_by ? `, then ${a.decided_by}` : ''}{a.note ? `: ${a.note}` : ''}</p>{a.can_decide ? <div className="mt-2 flex gap-2"><Action label="Confirm" size="sm" variant="primary" operation="rollout.alias_decide" base={{ ...base, alias_id: a.id, accept: true }} /><Action label="Refuse" size="sm" operation="rollout.alias_decide" base={{ ...base, alias_id: a.id, accept: false }} fields={[note('Reason')]} /></div> : null}</Row>)}</Section> : null}
        <div>
          <FilterChips label="Rows to show" current={show} options={[{ key: null, label: `All ${c.rows}`, href: at({}) }, ...STATES.filter(([k]) => c[k]).map(([k, label]) => ({ key: k, label: `${label} ${c[k]}`, href: at({ show: k }) }))]} />
          {!mapped && l.state === 'staging' ? <Notice tone="info">The rows are checked as soon as the columns are explained.</Notice> : null}
          <Section title="Rows" count={d.matching}>{d.rows.length ? d.rows.map((w) => <ImportRowItem key={w.id} w={w} d={d} work={can.work && mapped} />) : <Empty>No row here.</Empty>}</Section>
          {pages > 1 ? <nav aria-label="Pages" className="mt-3 flex items-center justify-between text-sm">{page > 1 ? <Link className={LINK} href={at({ show, page: page - 1 })}>Earlier rows</Link> : <span />}<span className="num text-muted">Page {page} of {pages}</span>{page < pages ? <Link className={LINK} href={at({ show, page: page + 1 })}>Later rows</Link> : <span />}</nav> : null}
        </div>
      </Split>
    </>
  );
}

function ImportRowItem({ w, d, work }: { w: ImportRow; d: ImportPage; work: boolean }) {
  const labels = new Map(d.fields.map((f) => [f.key, f])), href = w.open && w.target_type && w.target_id ? (w.target_type === 'person' ? '/admin/people' : subjectHref(w.target_type, w.target_id)) : null, linked = d.load.target === 'linked';
  const first = d.load.mapping.full_name ?? d.load.mapping.legal_name ?? d.load.mapping.title ?? d.load.mapping.name ?? d.load.mapping.label, title = first ? w.raw[first] : null;
  const options = [{ value: 'correct', label: 'Correct a value' }, { value: 'match', label: linked ? 'It is this record here' : 'It is the same as a record here' }, ...(w.similar || w.problem?.startsWith('Another row') ? [{ value: 'different', label: 'It is a different one. Add it' }] : []), ...(w.known ? [{ value: 'keep', label: 'Keep the record here as it is' }] : []), { value: 'omit', label: 'Leave this row out' }, ...(w.decided || Object.keys(w.corrections).length ? [{ value: 'again', label: 'Take my decision back' }] : [])];
  // Finance alone says if two suppliers are one company
  const allowed = d.can.settle ? options : options.filter((o) => ['correct', 'keep', 'again'].includes(o.value));
  const change = (f: FieldKind): FieldSpec => ({ name: f.key, label: f.label, into: 'values', showIf: { field: 'choice', equals: 'correct' }, defaultValue: w.corrections[f.key] ?? '', ...(f.kind === 'choice' ? { type: 'select' as const, options: f.choices!.map((x) => ({ value: x, label: word(x) })) } : {}), placeholder: f.kind === 'person' ? 'Employee number or email' : f.kind === 'date' ? '2027-03-31' : undefined });
  return (
    <Row emphasis={w.state === 'held'}>
      <div className="flex flex-wrap items-start justify-between gap-3"><p className="min-w-0 text-base font-semibold break-words"><span className="num font-normal text-muted">{w.key || 'No number'}</span> {title}</p><StateBadge kind="ro_row" state={w.state} /></div>
      {w.problem ? <p className="mt-1 font-semibold text-danger">{w.problem}</p> : null}
      {w.similar?.length ? <ul className="mt-1">{w.similar.map((s, n) => { const to = !s.open ? null : s.type === 'person' ? '/admin/people' : subjectHref(s.type, s.id); return <li key={`${s.id}:${n}`}>{to ? <Link className={LINK} href={to}><span className="num">{s.ref}</span> {s.title}</Link> : <><span className="num">{s.ref}</span> {s.title}</>}</li>; })}</ul> : null}
      {w.target_ref ? <p className="mt-1">Record here: {href ? <Link className={LINK} href={href}><span className="num">{w.target_ref}</span></Link> : <span className="num">{w.target_ref}</span>}</p> : null}
      {Object.keys(w.corrections).length ? <p className="mt-1">Corrected: {Object.entries(w.corrections).map(([k, v]) => `${labels.get(k)?.label ?? k} ${labels.get(k)?.kind === 'choice' ? word(v) : v}`).join(', ')}</p> : null}
      {w.reason ? <p className="mt-1 text-muted">{w.by}: {w.reason}</p> : null}
      <details className="mt-1"><summary className="tap inline-flex min-h-11 cursor-pointer items-center font-semibold text-brand pointer-fine:min-h-9">As in the source, row {w.line}</summary><dl className="mt-1 grid gap-x-4 gap-y-1 sm:grid-cols-2">{d.load.columns.map((k) => <div key={k} className="flex gap-2"><dt className="shrink-0 text-muted">{k}</dt><dd className="min-w-0 break-words">{w.raw[k] || 'Empty'}</dd></div>)}</dl></details>
      {work && (w.state !== 'same' || w.decided) ? <div className="mt-2"><Action label={w.state === 'held' ? 'Settle this row' : 'Change'} size="sm" variant={w.state === 'held' ? 'primary' : 'quiet'} operation="rollout.row" base={{ load_id: d.load.id, row_id: w.id }} title={`Row ${w.line}`} description="The source value stays visible beside your decision." fields={[pick('choice', 'What happens with it', allowed, { required: true, help: d.can.settle ? undefined : 'Finance decides if suppliers are the same or left out.' }), text('ref', 'Number of the record here', '', { required: true, showIf: { field: 'choice', equals: 'match' } }), ...d.fields.map(change), note('Reason', true, 'reason')]} /></div> : null}
    </Row>
  );
}
