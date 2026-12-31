import type { Metadata } from 'next';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDate, fmtDateTime, fmtNumber, fromLocalInput, toLocalInput } from '@/lib/format';
import { read } from '@/lib/core/queries';
import type { Interface, Space, SpaceConfig } from '@/lib/growth/types';
import { BASIS, options } from '@/lib/growth/words';
import { Buttons, Do, file, rows } from '@/components/growth/shared';
import { person } from '@/components/contracts/shared';
import { History } from '@/components/decision';
import { DocRef, LINK, note, pick, text } from '@/components/engineering/shared';
import { day, isId } from '@/components/stock/shared';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/form';
import { Badge, Empty, Facts, NextStep, Notice, PageHeader, Row, Section, Split, StateBadge } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Zone' };

function configFields(z: Space, c?: SpaceConfig) {
  return [
    text('place', 'Place in the zone', c?.place, { required: true }), text('equipment_ref', 'Equipment and serial number', c?.equipment_ref, { required: true }), pick('drawing_id', 'Drawing', z.documents, { required: true, defaultValue: c?.drawing_id ?? '' }), text('software_ref', 'Software and version', c?.software_ref, { required: true, help: 'Write "none" when there is none.' }), pick('build_id', 'Released build of ours', z.builds, { defaultValue: c?.build_id ?? '' }),
    text('setting_ref', 'Settings', c?.setting_ref, { required: true, help: 'The name of the saved settings. No password or access key.' }), text('rollback_ref', 'Way back', c?.rollback_ref, { required: true }), person('owner_id', 'Who maintains it', c?.owner_id), note('Why', true, 'reason'),
    ...(c ? [note('Why the other checks stay valid', true, 'rationale', 'Checks of the changed parts open again by themselves.')] : [rows('checks', 'Checks', [{ name: 'title', label: 'Check' }, { name: 'basis', label: 'Depends on', options: options(BASIS) }, { name: 'reviewer_id', label: 'Reviewer', options: z.reviewers }], { required: true, defaultRows: [{}] })]),
  ];
}

export default async function SpacePage({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ at?: string }> }) {
  const [{ id }, sp] = await Promise.all([params, searchParams]);
  const at = sp.at && /^\d{4}-\d\d-\d\dT\d\d:\d\d$/.test(sp.at) ? fromLocalInput(sp.at) : null;
  const z = isId(id) ? await read<Space | null>('get_space', { p_id: id, p_at: at }) : null;
  if (!z) notFound();
  const { can } = z, base = { zone_id: z.id }, project = z.project_id, mine = z.interfaces.find((i) => (i.can_give && ['open', 'returned'].includes(i.state)) || (i.can_take && i.state === 'submitted')), test = z.configs.find((c) => c.state !== 'replaced' && c.checks.some((k) => k.mine && ['open', 'fail'].includes(k.state)));
  return (
    <>
      <PageHeader back={{ href: '/spaces', label: 'Smart Spaces' }} kicker={<><span className="num">{z.ref}</span> · Zone</>} title={z.name} state={<StateBadge kind="sp_zone" state={z.credited_at ? 'accepted' : 'open'} />} />
      {z.credited_at ? <NextStep idle text={`Accepted by ${z.credited_by_name}, ${fmtDateTime(z.credited_at)}. The milestone counts once.`} />
        : mine ? <NextStep mine text={mine.can_give && mine.state !== 'submitted' ? `Hand over: ${mine.title}.` : `Check the handoff: ${mine.title}.`}><a className={LINK} href={`#${mine.id}`}>Open it</a></NextStep>
        : test ? <NextStep mine text={`Test ${test.place}.`}><a className={LINK} href={`#${test.id}`}>Open it</a></NextStep>
        : z.blocks.length ? <NextStep text={z.blocks[0]}>{z.blocks.length > 1 ? <ul className="mt-1 list-disc pl-5 text-sm">{z.blocks.slice(1).map((b) => <li key={b}>{b}</li>)}</ul> : null}</NextStep>
        : <NextStep mine={can.accept} text="Every handoff and check is done. A reviewer records the shared acceptance.">{can.accept ? <Do op="space.accept" base={base} variant="primary" label="Accept the zone" title="Accept the zone" description={`Completes the milestone ${z.milestone} once.`} fields={[note('What was tried together'), file('document_id', 'Record of the shared test', { project, required: true })]} /> : null}</NextStep>}
      {at ? <Notice tone="info" title={`Installations as they were on ${fmtDateTime(at)}`}><Link className={LINK} href={`/spaces/${z.id}`}>Show what is installed now</Link></Notice> : null}
      <Split sideLabel="This zone" side={<>
        <Section title="Details"><Facts items={[['Project', <Link key="p" className={LINK} href={`/projects/${project}`}>{z.project.name}</Link>], ['Milestone', z.milestone], ['Weight of the milestone', z.weight !== null ? fmtNumber(z.weight) : null], ['Acceptance', z.credit_note], ['Record', z.credit_document ? <DocRef key="d" doc={z.credit_document} /> : null]]} /></Section>
        <Section title="Look back"><form method="get" action={`/spaces/${z.id}`} className="px-4 py-3 sm:px-5"><label className="text-sm font-medium" htmlFor="at">What was installed at this time</label><div className="mt-1 flex gap-2"><Input id="at" name="at" type="datetime-local" required max={toLocalInput(new Date())} defaultValue={sp.at && at ? sp.at : ''} className="flex-1" /><Button type="submit">Show</Button></div></form></Section>
        <Section title="History"><History events={z.history} /></Section></>}>
        <Section title="Handoffs between teams" count={z.interfaces.filter((i) => i.state !== 'verified').length} action={can.manage && !z.credited_at ? <Do op="space.interface" kit="interface" size="sm" base={base} label="Add a handoff" title="Handoff between two teams" fields={[text('title', 'What is handed over', '', { required: true }), pick('from_package_id', 'From', z.packages, { required: true }), pick('to_package_id', 'To', z.packages, { required: true }), note('What the next team needs', true, 'required'), pick('giver_id', 'Who gives', z.people, { required: true }), pick('receiver_id', 'Who receives', z.people, { required: true }), day('due_on', 'Due', undefined, { required: true })]} /> : null}>
          {z.interfaces.length ? z.interfaces.map((i) => <Handoff key={i.id} i={i} project={project} manage={can.manage} />) : <Empty>No handoff is recorded.</Empty>}</Section>
        <Section title={at ? 'Installed then' : 'Installed'} count={z.configs.filter((c) => at || c.state !== 'replaced').length} action={can.config && !at ? <Do op="space.config" kit="config" size="sm" base={base} label="Record an installation" title="Record an installation" fields={configFields(z)} /> : null}>
          {z.configs.length ? z.configs.map((c) => <Installed key={c.id} c={c} z={z} past={Boolean(at)} />) : <Empty>{at ? 'Nothing was installed at that time.' : 'Nothing is installed yet.'}</Empty>}</Section>
      </Split>
    </>
  );
}

function Handoff({ i, project, manage }: { i: Interface; project: string; manage: boolean }) {
  const base = { interface_id: i.id };
  return (
    <div id={i.id}><Row emphasis={i.late || i.state === 'returned'}>
      <div className="flex flex-wrap justify-between gap-2"><p className="font-semibold">{i.title}</p><StateBadge kind="sp_interface" state={i.state} /></div><p>{i.required}</p>
      <p className="num text-muted">{i.from} to {i.to}. {i.giver_name} gives, {i.receiver_name} receives. <span className={i.late ? 'font-semibold text-danger' : undefined}>Due {fmtDate(i.due_on)}</span></p>{i.answer ? <p>{i.answer}</p> : null}<DocRef doc={i.document} />
      <Buttons>{i.can_give && ['open', 'returned'].includes(i.state) ? <Do op="space.interface" size="sm" variant="primary" base={{ ...base, step: 'submit' }} label="Hand it over" title={i.title} fields={[file('document_id', 'Record that proves it', { project, required: true })]} /> : null}
        {i.can_take && i.state === 'submitted' ? <><Do op="space.interface" size="sm" variant="primary" base={{ ...base, step: 'verify' }} label="It is right" title={`Accept: ${i.title}`} fields={[note('What you checked', true, 'answer')]} /><Do op="space.interface" size="sm" base={{ ...base, step: 'return' }} label="Send back" title={`Send back: ${i.title}`} fields={[note('What is missing', true, 'answer')]} /></> : null}
        {manage && i.state === 'verified' ? <Do op="space.interface" size="sm" variant="quiet" base={{ ...base, step: 'reopen' }} label="Open again" title={`Open again: ${i.title}`} fields={[note('Why', true, 'answer')]} /> : null}</Buttons>
    </Row></div>
  );
}

function Installed({ c, z, past }: { c: SpaceConfig; z: Space; past: boolean }) {
  const old = c.state === 'replaced';
  return (
    <div id={c.id}><Row>
      <div className="flex flex-wrap justify-between gap-2"><p className="font-semibold">{c.place} <span className="num font-normal text-muted">setup {c.no}</span></p><StateBadge kind="sp_config" state={c.state} /></div>
      <p>{c.equipment_ref}. {c.software_ref}. Settings {c.setting_ref}</p><p className="num text-muted">From {fmtDateTime(c.from_at)}{c.until_at ? ` to ${fmtDateTime(c.until_at)}` : ''}. Maintained by {c.owner_name}. Way back: {c.rollback_ref}</p><p>{c.reason}{c.changed?.length ? <span className="text-muted"> Changed: {c.changed.map((x) => (BASIS[x] ?? x).toLowerCase()).join(', ')}</span> : null}</p><DocRef doc={c.drawing} />
      <ul className="mt-2 divide-y divide-rule rounded-md border border-rule">{c.checks.map((k) => <li key={k.id} className="px-3 py-2"><div className="flex flex-wrap items-center justify-between gap-2"><span className="font-medium">{k.title}</span><StateBadge kind="sp_check" state={k.state} /></div><p className="text-muted">{k.reviewer_name}. Depends on {k.basis.map((b) => (BASIS[b] ?? b).toLowerCase()).join(', ')}{k.at ? `. ${fmtDateTime(k.at)}` : ''}</p>{k.note ? <p>{k.note}</p> : null}{k.rationale ? <p className="text-muted">Still valid: {k.rationale}</p> : null}<DocRef doc={k.document} />
        {k.mine && !old && !past && ['open', 'fail'].includes(k.state) ? <Buttons><Do op="space.check" size="sm" variant="primary" base={{ check_id: k.id }} label="Record the test" title={`${k.title}, ${c.place}`} fields={[pick('result', 'Result', [{ value: 'pass', label: 'Passed' }, { value: 'fail', label: 'Failed' }], { required: true }), note('What you did and saw'), file('document_id', 'Test record', { project: z.project_id, required: true })]} /></Buttons> : null}</li>)}</ul>
      {z.can.config && !old && !past ? <Buttons><Do op="space.config" size="sm" base={{ config_id: c.id }} label="Record a change" title={`Change ${c.place}`} description="The earlier setup stays readable. Only checks of the changed parts open again." fields={configFields(z, c)} /></Buttons> : null}
      {old ? <Badge>Replaced</Badge> : null}
    </Row></div>
  );
}
