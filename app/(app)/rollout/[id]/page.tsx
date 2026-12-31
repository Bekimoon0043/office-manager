import type { Metadata } from 'next';
import { notFound } from 'next/navigation';
import { fmtDateTime } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { SOURCE_KIND, type Check, type Release } from '@/lib/rollout';
import { Action } from '@/components/action';
import { person } from '@/components/contracts/shared';
import { History } from '@/components/decision';
import { LINK, note, pick, text } from '@/components/engineering/shared';
import { isId } from '@/components/stock/shared';
import { AssignButton, CheckItem, DefectRow, LoadRow, count, defectFields, isLate, releaseFields } from '@/components/rollout/parts';
import { ImportForm } from '@/components/rollout/import-form';
import { Decide, Switch } from '@/components/rollout/switch';
import { Training, Trial } from '@/components/rollout/trial';
import { Badge, Empty, Facts, NextStep, PageHeader, Row, RowLink, Section, Split, StateBadge, StatTiles, Tabs } from '@/components/ui/display';
import Link from 'next/link';

export const metadata: Metadata = { title: 'Release' };
const VIEWS = [['overview', 'Ready or not'], ['scope', 'Scope'], ['records', 'Records'], ['tests', 'Tests'], ['problems', 'Problems'], ['training', 'Training'], ['trial', 'Trial and recovery'], ['switch', 'Switch-over'], ['decision', 'Decision']] as const;
type View = (typeof VIEWS)[number][0];
/** Where each control is worked on. */
const PLACE: Record<string, View> = { G01: 'scope', G02: 'scope', G03: 'scope', G04: 'records', G06: 'tests', G07: 'tests', G08: 'problems', G09: 'training', G10: 'trial', G11: 'trial', G12: 'switch', G13: 'switch' };
const PLACE_NAME: Record<string, string> = Object.fromEntries(VIEWS);

export default async function ReleasePage({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ view?: string }> }) {
  const [{ id }, sp] = await Promise.all([params, searchParams]);
  const d = isId(id) ? await read<Release | null>('get_release', { p_id: id }) : null;
  if (!d) notFound();
  const { release: r, can } = d, view = (VIEWS.find(([k]) => k === sp.view)?.[0] ?? 'overview') as View, href = (v: View) => `/rollout/${r.id}?view=${v}`, base = { release_id: r.id };
  const waiting = d.items.filter((i) => i.can.check), agree = d.items.filter((i) => i.can.agree).length + d.processes.filter((p) => p.can_agree).length;
  const n: Partial<Record<View, number>> = { problems: d.defects.filter((x) => ['open', 'fixed'].includes(x.state)).length, records: d.loads.filter((l) => ['staging', 'signed'].includes(l.state)).length };
  return (
    <>
      <div><PageHeader back={{ href: '/rollout', label: 'Rollout' }} kicker={<><span className="num">{r.ref}</span> · Release</>} title={r.title} state={<><StateBadge kind="ro_release" state={r.state} /><Badge>Revision {r.revision}</Badge></>}
        actions={<>{can.defect ? <Action label="Report a problem" operation="rollout.defect" base={base} fields={defectFields()} /> : null}{can.edit ? <Action label="Change" operation="rollout.save" base={base} title="Change the release" description="A new scope, version or setting starts a new revision. Earlier results must then be run or confirmed again." fields={releaseFields(r)} /> : null}</>} /></div>
      <Next d={d} waiting={waiting} agree={agree} href={href} />
      <Tabs current={view} tabs={VIEWS.filter(([k]) => d.team || !['records', 'decision'].includes(k)).map(([key, label]) => ({ key, label, href: href(key), count: n[key] || undefined }))} />
      {view === 'scope' ? <Scope d={d} /> : view === 'records' ? <Records d={d} /> : view === 'tests' ? <Tests d={d} /> : view === 'problems' ? <Problems d={d} /> : view === 'training' ? <Training d={d} /> : view === 'trial' ? <Trial d={d} /> : view === 'switch' ? <Switch d={d} /> : view === 'decision' ? <Decide d={d} /> : <Overview d={d} waiting={waiting} href={href} />}
    </>
  );
}

function Next({ d, waiting, agree, href }: { d: Release; waiting: Check[]; agree: number; href: (v: View) => string }) {
  const { release: r, can } = d, stop = d.stops.find((s) => !s.reopened_at), open = Object.values(d.blocks).flat().length, go = (v: View, label: string) => <Link className={LINK} href={href(v)}>{label}</Link>;
  if (r.state === 'closed') return <NextStep idle text={`Closed on ${fmtDateTime(r.closed_at)}. ${r.close_note ?? ''}`} />;
  if (stop) return <NextStep mine={can.reopen} label="Stopped" text={`Do not use the platform for this work. Write in: ${stop.register}.`} holder={stop.recovery}>{go('switch', 'Open the stop and the register')}</NextStep>;
  if (can.vote) return <NextStep mine text="Look at the evidence and decide go or hold.">{go('decision', 'Open the decision')}</NextStep>;
  if (waiting.length) return <NextStep mine text={waiting.length === 1 ? `Check the evidence: ${waiting[0].title}.` : `${waiting.length} checks wait for you.`}><a className={LINK} href={`${href('overview')}#waiting`}>See them</a></NextStep>;
  if (agree) return <NextStep mine text={`${count(agree, 'part')} of the scope ${agree === 1 ? 'is' : 'are'} left out and ${agree === 1 ? 'needs' : 'need'} your agreement.`}>{go('scope', 'Open the scope')}</NextStep>;
  if (d.recoveries.some((x) => x.can_confirm) || d.days.some((x) => x.can_explain)) return <NextStep mine text={d.recoveries.some((x) => x.can_confirm) ? 'Confirm that the recovered records are usable.' : 'Explain the open difference of the trial.'}>{go('trial', 'Open the trial')}</NextStep>;
  if (r.state === 'go') return <NextStep mine={can.start} text={`Both managers said go. The start is planned for ${fmtDateTime(r.starts_at)}.`} holder={r.coordinator}>{go('switch', 'Open the switch-over')}</NextStep>;
  if (r.state === 'live') { const next = d.items.find((i) => (i.kind === 'follow' || ['CT08', 'CT09'].includes(i.code)) && i.state !== 'checked'); return <NextStep mine={next?.can.done} idle={!next} text={next ? `In use. Next review: ${next.title}, ${fmtDateTime(next.due_at)}.` : 'In use. Every review is done.'} holder={next?.owner}>{go('switch', 'Open the reviews')}</NextStep>; }
  if (r.state === 'deciding') return <NextStep text="The managers are deciding." holder="management" />;
  return open ? <NextStep mine={can.lead} text={`${count(open, 'open point')} before the managers can say go.`} holder={r.coordinator} /> : <NextStep mine={can.meeting} text="No point is open. Open the decision of the managers." holder={r.coordinator}>{can.meeting ? go('decision', 'Open the decision') : null}</NextStep>;
}

function Overview({ d, waiting, href }: { d: Release; waiting: Check[]; href: (v: View) => string }) {
  const { release: r } = d, gates = d.items.filter((i) => i.kind === 'gate'), ready = gates.filter((g) => !d.blocks[g.code]?.length).length, bad = d.defects.filter((x) => ['open', 'fixed'].includes(x.state) && ['S1', 'S2'].includes(x.severity)).length;
  const late = d.items.filter((i) => isLate(i) && !waiting.includes(i)), lateAll = d.items.filter(isLate).length, before = ['preparing', 'deciding', 'hold', 'go'].includes(r.state), sorted = [...gates].sort((a, b) => Number(!d.blocks[a.code]?.length) - Number(!d.blocks[b.code]?.length));
  return (
    <>
      <StatTiles items={[
        before && { label: 'Controls ready', value: <>{ready} of {gates.length}</>, tone: ready === gates.length ? 'ok' : undefined }, d.team && { label: 'Critical or major problems', value: bad, tone: bad ? 'danger' : undefined, href: href('problems') }, { label: 'Late checks', value: lateAll, tone: lateAll ? 'danger' : undefined },
        before && { label: 'Trial days in a row', value: <>{d.trial.days} of {d.trial.need}</>, href: href('trial') },
      ]} />
      {waiting.length ? <Section id="waiting" title="Waiting for your check" count={waiting.length} className="mb-5">{waiting.map((i) => <CheckItem key={i.id} i={i} release={r.id} />)}</Section> : null}
      <Split sideLabel="The release" side={<>
        <Section title="This release"><Facts items={[['Covers', r.scope], ['Coordinator', r.coordinator], ['Backup', r.backup], ['Software', <span key="b" className="num">{r.build}</span>], ['Database', r.database_version], ['Settings', r.configuration], ['Data', r.dataset], ['Start', r.starts_at ? <span key="s" className="num">{fmtDateTime(r.starts_at)}</span> : 'Not set'], ['Restrictions', r.restrictions], ['It stops when', r.stop_conditions]]} /></Section>
        {d.history.length ? <Section title="History"><History events={d.history} /></Section> : null}
      </>}>
        {late.length ? <Section title="Late" count={late.length}>{late.slice(0, 8).map((i) => <RowLink key={i.id} href={['test', 'exercise'].includes(i.kind) ? `/rollout/tests/${i.id}` : href(i.kind === 'batch' ? 'records' : ['cutover', 'follow'].includes(i.kind) ? 'switch' : 'overview')} title={i.title} meta={<span>With {i.state === 'done' ? i.checker : i.owner ?? 'nobody'}</span>} right={<span className="num font-semibold text-danger">Was due {fmtDateTime(i.due_at)}</span>} />)}</Section> : null}
        <Section title="Release controls" action={d.can.lead && before ? <AssignButton items={gates} release={r.id} /> : null}>{sorted.map((g) => <CheckItem key={g.id} i={g} release={r.id} elsewhere={waiting.includes(g)} blocks={before ? d.blocks[g.code] : []}>{before && PLACE[g.code] && d.blocks[g.code]?.length && (d.team || PLACE[g.code] !== 'records') ? <Link className={`${LINK} mt-2 inline-block`} href={href(PLACE[g.code])}>Open {PLACE_NAME[PLACE[g.code]].toLowerCase()}</Link> : null}</CheckItem>)}</Section>
      </Split>
    </>
  );
}

function Scope({ d }: { d: Release }) {
  const { release: r, can } = d, base = { release_id: r.id }, policies = d.items.filter((i) => i.kind === 'policy');
  type P = Release['processes'][number];
  const fields = (p?: P) => [
    text('name', 'Kind of work', p?.name, { required: true, placeholder: 'For example: purchase requests' }), pick('included', 'In this release', [{ value: 'true', label: 'Yes, it moves' }, { value: 'false', label: 'No, it is left out' }], { required: true, defaultValue: p ? String(p.included) : 'true' }), text('old_source', 'Record that counts until now', p?.old_source, { required: true }),
    text('new_source', 'Record that counts from the start', p?.new_source, { showIf: { field: 'included', equals: 'true' }, required: true }), person('owner_id', 'Owner', p?.owner_id, { showIf: { field: 'included', equals: 'true' } }), person('backup_id', 'Backup', p?.backup_id, { showIf: { field: 'included', equals: 'true' } }),
    { ...note('Why it is left out', true, 'reason'), defaultValue: p?.reason ?? '', showIf: { field: 'included', equals: 'false' } },
  ];
  return (
    <>
      <Section title="Kinds of work" count={d.processes.length} className="mb-5" action={can.edit ? <Action label="Add" size="sm" variant="primary" operation="rollout.process" base={base} title="Add a kind of work" fields={fields()} /> : null}>
        {d.processes.length ? d.processes.map((p) => <Row key={p.id} emphasis={p.can_agree}>
          <div className="flex flex-wrap items-start justify-between gap-3"><p className="text-base font-semibold">{p.name}</p>{p.included ? <Badge tone="ok">Moves</Badge> : <Badge tone={p.agreed_by ? 'neutral' : 'warn'}>{p.agreed_by ? 'Left out' : 'Left out, not agreed'}</Badge>}</div>
          <p>{p.included ? <>{p.old_source} until the start, then {p.new_source}. <span className="text-muted">Owner {p.owner}, backup {p.backup}.</span></> : <>{p.old_source} still counts. {p.reason} <span className="text-muted">{p.agreed_by ? `Agreed by ${p.agreed_by}.` : `Proposed by ${p.proposed_by}.`}</span></>}</p>
          <div className="mt-2 flex flex-wrap gap-2 empty:hidden">{p.can_agree ? <Action label="Agree to leave it out" size="sm" variant="primary" operation="rollout.agree" base={{ ...base, process_id: p.id }} confirm={`${p.old_source} stays the record that counts for ${p.name}.`} /> : null}{can.edit ? <><Action label="Change" size="sm" operation="rollout.process" base={{ ...base, process_id: p.id }} title={p.name} fields={fields(p)} /><Action label="Remove" size="sm" variant="quiet" operation="rollout.drop" base={{ ...base, process_id: p.id }} confirm="It disappears from the list of this release." /></> : null}</div>
        </Row>) : <Empty>Name every kind of work that moves, and what is left out.</Empty>}
      </Section>
      <Section title="Decisions of the company" count={policies.length} className="mb-5" action={<Link className={LINK} href="/admin/policies">Policy settings</Link>}>{policies.map((i) => <CheckItem key={i.id} i={i} release={r.id} />)}</Section>
      {d.controls.length ? <Section title="Which record counted when" count={d.controls.length}>{d.controls.map((c) => <Row key={`${c.process}${c.from_at}${c.kind}`} className="flex flex-wrap justify-between gap-3"><span><span className="font-semibold">{c.process}</span>: {c.source}{c.reason ? <span className="block text-muted">{c.reason}, {c.by}</span> : null}</span><span className="flex flex-wrap items-center gap-3"><Badge tone={c.kind === 'continuity' ? 'danger' : 'neutral'}>{SOURCE_KIND[c.kind]}</Badge><span className="num text-muted">{fmtDateTime(c.from_at)} to {c.until_at ? fmtDateTime(c.until_at) : 'now'}</span></span></Row>)}</Section> : null}
    </>
  );
}

function Records({ d }: { d: Release }) {
  const { release: r, can } = d, batches = d.items.filter((i) => i.kind === 'batch');
  return (
    <>
      {can.import ? <Section title="Bring records in" className="mb-5"><ImportForm release={r.id} batches={batches.filter((b) => b.included).map((b) => ({ id: b.id, code: b.code, title: b.title }))} /></Section> : null}
      <Section title="Imports" count={d.loads.length} className="mb-5">{d.loads.length ? d.loads.map((l) => <LoadRow key={l.id} l={l} />) : <Empty>No records were brought in yet.</Empty>}</Section>
      <Section title="The ten kinds of records" action={can.lead ? <AssignButton items={batches} release={r.id} /> : null}>{batches.map((b) => { const own = d.loads.filter((l) => l.code === b.code && l.state !== 'cancelled'); return <CheckItem key={b.id} i={b} release={r.id}>{own.length ? <p className="mt-1 num text-muted">{count(own.length, 'import')}, {own.filter((l) => l.state === 'loaded').length} loaded</p> : null}</CheckItem>; })}</Section>
    </>
  );
}

function Tests({ d }: { d: Release }) {
  const group = (kind: Check['kind'], title: string) => {
    const rows = d.items.filter((i) => i.kind === kind), passed = rows.filter((i) => i.included && i.state === 'passed').length, inside = rows.filter((i) => i.included).length;
    return <Section title={title} className="mb-5" action={<span className="flex items-center gap-3"><span className="num text-sm text-muted">{passed} of {inside} passed</span>{d.can.lead ? <AssignButton items={rows} release={d.release.id} /> : null}</span>}>{rows.map((i) => <RowLink key={i.id} href={`/rollout/tests/${i.id}`} emphasis={i.can.agree || (i.included && ['fail', 'blocked', 'returned'].includes(i.state))} refText={i.code} title={i.title} meta={<><span>{i.included ? `With ${i.owner ?? 'nobody'}` : i.agreed_by ? `Left out, agreed by ${i.agreed_by}` : 'Left out, not agreed'}</span>{i.attempts ? <span className="num">{count(i.attempts, 'attempt')}</span> : null}</>} right={<StateBadge kind="ro_check" state={i.included ? i.state : 'out'} />} />)}</Section>;
  };
  return <>{group('test', 'Technical tests')}{group('exercise', 'Exercises with employees')}</>;
}

function Problems({ d }: { d: Release }) {
  const open = d.defects.filter((x) => ['open', 'fixed'].includes(x.state)), rest = d.defects.filter((x) => !open.includes(x));
  return <><Section title="Open" count={open.length} className="mb-5">{open.length ? open.map((x) => <DefectRow key={x.id} d={x} />) : <Empty>{d.team ? 'No open problem.' : 'You have no open problem in this release.'}</Empty>}</Section>{rest.length ? <Section title="Settled" count={rest.length}>{rest.map((x) => <DefectRow key={x.id} d={x} />)}</Section> : null}</>;
}
