import Link from 'next/link';
import { fmtDate, fmtDateTime, fmtNumber } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { choose } from '@/lib/stock';
import { CLASSES, FAULTS, WRONG, type Provider, type Recovery, type Service, type Setup } from '@/lib/assist';
import { Action } from '@/components/action';
import { person } from '@/components/contracts/shared';
import { LINK, note, pick, text } from '@/components/engineering/shared';
import { Badge, Empty, Facts, Notice, PageHeader, Row, RowLink, Section, StateBadge, Tabs } from '@/components/ui/display';

export const metadata = { title: 'Assistance services' };
const VIEWS = [['open', 'Standing still'], ['services', 'Services'], ['model', 'Language model'], ['figures', 'Results']] as const;

export default async function ServicePage({ searchParams }: { searchParams: Promise<{ view?: string }> }) {
  const sp = await searchParams, view = VIEWS.find(([k]) => k === sp.view)?.[0] ?? 'open';
  const [s, r] = await Promise.all([read<Setup | null>('assist_setup'), read<Recovery | null>('assist_recovery')]);
  if (!s || !r) return <div><PageHeader title="Assistance services" /><Notice tone="info" title="For IT and management">IT, management and the owners of the services work here. <Link className={LINK} href="/assist">Go to Assistance</Link></Notice></div>;
  return (
    <>
      <div><PageHeader back={{ href: '/assist', label: 'Assistance' }} title="Assistance services" actions={<Action label="Report a wrong result" operation="assist.report" description="A disclosure, a decision, a double action or a hidden deadline pauses the service at once." fields={[pick('service', 'Service', s.services.map((x) => ({ value: x.code, label: x.name })), { required: true }), pick('kind', 'What went wrong', choose(WRONG), { required: true }), note('What happened', true, 'text')]} />} /></div>
      <Tabs current={view} tabs={VIEWS.map(([key, label]) => ({ key, label, href: `/assist/service?view=${key}`, count: key === 'open' ? r.jobs.length + r.intakes.length : undefined }))} />
      {view === 'open' ? <Standing r={r} repair={s.can.manage || s.can.it} /> : view === 'services' ? <div className="grid items-start gap-5 xl:grid-cols-2">{s.services.map((x) => <ServiceItem key={x.code} x={x} s={s} />)}</div> : view === 'model' ? <Model s={s} /> : <Results s={s} />}
    </>
  );
}

function Standing({ r, repair }: { r: Recovery; repair: boolean }) {
  return <>
    <Section title="Documents that wait" count={r.jobs.length} className="mb-5">{r.jobs.length ? r.jobs.map((j) => <RowLink key={j.id} href={j.open ? (j.purpose === 'read' ? `/assist/readings/${j.id}` : null) : null} refText={j.ref} title={j.subject ?? j.service} meta={<>{j.error ? <span className="font-semibold text-danger">{FAULTS[j.error] ?? j.error}</span> : null}<span>{j.owner ? `With ${j.owner}` : j.purpose === 'explain' ? 'Report explanation' : 'Nobody is named'}</span>{j.attempts ? <span className="num">Tried {j.attempts} {j.attempts === 1 ? 'time' : 'times'}</span> : null}{j.next_try_at ? <span className="num">Next try {fmtDateTime(j.next_try_at)}</span> : null}</>} right={<><StateBadge kind="ai_job" state={j.state} />{j.due_at ? <span className="num text-muted">Due {fmtDateTime(j.due_at)}</span> : null}</>} />) : <Empty>No document stands still.</Empty>}</Section>
    {r.intakes.length ? <Section title="Received files that are late" count={r.intakes.length} className="mb-5">{r.intakes.map((i) => <RowLink key={i.id} href={i.open ? `/assist/files/${i.id}` : null} refText={i.ref} title="Received file" meta={<span>With {i.owner ?? 'nobody'}</span>} right={<span className="num text-danger">Was due {fmtDateTime(i.due_at)}</span>} />)}</Section> : null}
    <Section title="Report explanations not shown" count={r.withheld.length} className="mb-5">{r.withheld.length ? r.withheld.map((x) => <RowLink key={x.id} href={x.open ? `/reports/${x.report_id}?edition=${x.edition}` : null} title={<>Report of <span className="num">{fmtDate(x.on)}</span>, edition <span className="num">{x.edition}</span></>} meta={<span>{x.state === 'withheld' ? `${x.numbers} ${x.numbers === 1 ? 'number is' : 'numbers are'} not in the report` : `${x.reason ?? 'Withdrawn'}. Read by ${x.readers}`}</span>} right={<Badge>{x.state === 'withheld' ? 'Not shown' : 'Withdrawn'}</Badge>} />) : <Empty>None in the last 30 days.</Empty>}</Section>
    <Section title="Automatic runs" className="mb-5">{r.runs.length ? r.runs.map((x) => <Row key={x.job} className="flex flex-wrap justify-between gap-3"><span>{x.job === 'tick' ? 'Reminders, renewals and reports' : 'Check for missing reports'}</span><span className={x.ok && !x.late ? 'num' : 'num font-semibold text-danger'}>{!x.ok ? 'Failed ' : x.late ? 'Too long ago ' : ''}{fmtDateTime(x.at)}</span></Row>) : <Empty>No run is recorded yet. Start the worker.</Empty>}
      {r.missed.map((x) => <Row key={x.on} className="text-danger">Reports of <span className="num">{fmtDate(x.on)}</span> are {x.state === 'absent' ? 'missing' : 'incomplete'}.{repair ? <> <Link className={LINK} href="/reports/service">Repair</Link></> : null}</Row>)}</Section>
  </>;
}

function ServiceItem({ x, s }: { x: Service; s: Setup }) {
  const now = x.configs.find((c) => c.current), next = x.configs.find((c) => c.state === 'proposed'), back = x.configs.filter((c) => c.state === 'approved' && !c.current), base = { service: x.code };
  return (
    <Section title={x.name} action={<span className="flex items-center gap-2">{x.open ? <span className="num text-sm text-muted">{x.open} open</span> : null}<StateBadge kind="ai_choice" state={x.state} /></span>}>
      <p className="px-4 pt-3 pb-1.5 text-sm">{x.purpose}</p>
      <Facts items={[['A person decides', x.checkpoint], ['Without it', x.manual], ['Owner', x.owner ?? <span key="o" className="font-semibold text-danger">Nobody is named</span>], ['Stands in', x.backup], ['Works with', x.uses_model ? (x.model_on ? 'The approved language model' : 'People fill in the details. No language model is approved') : 'Fixed rules only'], ['Paused', x.state === 'paused' ? `${x.reason ?? ''} (${x.paused_by ?? 'System'}, ${fmtDateTime(x.paused_at)})` : null], ['Instruction', now ? `Version ${now.version}` : null]]} />
      {next ? <Row><p className="font-semibold">Proposed instruction, version <span className="num">{next.version}</span></p><p className="text-muted">{next.by}: {next.note}</p><p className="mt-2 whitespace-pre-wrap rounded-sm bg-ground px-3 py-2">{next.text}</p>{next.can_decide ? <div className="mt-3 flex flex-wrap gap-2"><Action label="Approve" variant="primary" operation="assist.approve" base={{ config_id: next.id, accept: true }} confirm="New documents use this instruction from now on." /><Action label="Refuse" operation="assist.approve" base={{ config_id: next.id, accept: false }} fields={[note('Reason', true)]} /></div> : null}</Row> : null}
      <div className="flex flex-wrap gap-2 px-4 py-3">
        {s.can.manage ? <Action label="Name the owner" operation="assist.owner" base={base} fields={[person('owner_id', 'Owner', x.owner_id), person('backup_id', 'Stands in', x.backup_id, { required: false })]} /> : null}
        {x.can_pause ? <Action label="Pause" operation="assist.pause" base={base} description="Reminders and people go on. Only this service stops." fields={[note('Reason', true, 'reason')]} /> : null}
        {x.can_restart ? <Action label="Restart" variant="primary" operation="assist.restart" base={base} fields={[note('What was corrected and tested', true, 'reason')]} /> : x.state === 'paused' ? <p className="text-sm text-muted">Somebody other than the person who paused it restarts it.</p> : null}
        {s.can.config && x.uses_model && !next ? <Action label="Change the instruction" operation="assist.config" base={base} fields={[note('Instruction', true, 'instructions', undefined), text('change_note', 'What changes and why', '', { required: true })].map((f) => (f.name === 'instructions' ? { ...f, defaultValue: now?.text ?? '' } : f))} /> : null}
        {back.length ? <Action label="Return to an earlier instruction" operation="assist.rollback" base={base} description="Everything prepared with the present version is checked again." fields={[pick('config_id', 'Version', back.map((c) => ({ value: c.id, label: `Version ${c.version}: ${c.note}` })), { required: true }), note('Reason', true, 'reason')]} /> : null}
      </div>
    </Section>
  );
}

function Model({ s }: { s: Setup }) {
  const on = s.providers.find((p) => p.state === 'approved'), asked = s.providers.find((p) => p.state === 'proposed'), users = s.services.filter((x) => x.uses_model);
  return <>
    <Notice tone={on ? 'ok' : 'info'} title={on ? `${on.provider}, ${on.model}` : 'No language model is in use'}>{on ? 'It reads only the kinds of records named below. A person checks everything it prepares.' : 'People fill in the details themselves. Nothing leaves the platform. IT proposes a provider and a manager decides.'}</Notice>
    <div className="mb-5 flex flex-wrap gap-2">
      {s.can.it && !asked ? <Action label="Propose a provider" variant={on ? 'secondary' : 'primary'} operation="assist.provider" description="Take the answers from the contract with the provider. Never enter a key here. The key belongs to the settings of the worker." fields={[
        text('provider', 'Provider', 'Anthropic', { required: true }), text('model', 'Model', 'claude-opus-5-6', { required: true }), { name: 'services', label: 'Services that may use it', type: 'multiselect', required: true, options: users.map((x) => ({ value: x.code, label: x.name })) }, { name: 'classes', label: 'Records it may read', type: 'multiselect', required: true, options: choose(CLASSES) },
        text('location', 'Where the data is processed', '', { required: true }), text('retention', 'How long the provider keeps it', '', { required: true }), text('reuse', 'May the provider use it for training', '', { required: true }), text('access_roles', 'Who at our company can enter the account', '', { required: true }), text('deletion', 'How our data is deleted', '', { required: true }),
      ]} /> : null}
      {on ? <Action label="Switch the model off" variant="danger" operation="assist.stop" description="Open documents go to people at once." fields={[note('Reason', true, 'reason')]} /> : null}
    </div>
    <Section title="Decisions" count={s.providers.length} className="mb-5">{s.providers.length ? s.providers.map((p) => <ProviderItem key={p.id} p={p} names={new Map(users.map((x) => [x.code, x.name]))} />) : <Empty>Nothing was proposed yet.</Empty>}</Section>
  </>;
}

function ProviderItem({ p, names }: { p: Provider; names: Map<string, string> }) {
  return <div className="border-b border-rule"><div className="flex flex-wrap items-center justify-between gap-3 px-4 py-3"><p className="font-semibold">{p.provider}, <span className="num">{p.model}</span></p><StateBadge kind="ai_choice" state={p.state} /></div>
    <Facts items={[['May read', p.classes.map((c) => CLASSES[c] ?? c).join(', ')], ['For', p.services.map((c) => names.get(c) ?? c).join(', ')], ['Processed in', p.location], ['Kept', p.retention], ['Training', p.reuse], ['Account', p.access_roles], ['Deletion', p.deletion], ['Proposed by', `${p.proposed_by}, ${fmtDateTime(p.proposed_at)}`], ['Decided by', p.decided_by], ['Reason', p.decision_note]]} />
    {p.can_decide ? <div className="flex flex-wrap gap-2 px-4 py-3"><Action label="Allow it" variant="primary" operation="assist.decide" base={{ provider_id: p.id, accept: true }} confirm="The named kinds of records may then be sent to this provider." /><Action label="Refuse" operation="assist.decide" base={{ provider_id: p.id, accept: false }} fields={[note('Reason', true)]} /></div> : null}</div>;
}

function Results({ s }: { s: Setup }) {
  const pct = (n: number | null) => (n === null ? 'No value yet' : `${fmtNumber(n)}%`);
  return <Section title="Results by kind of document" className="mb-5">{s.figures.length ? s.figures.map((f) => <div key={f.kind} className="border-b border-rule"><p className="px-4 pt-3 font-semibold">{f.kind}</p>
    <Facts items={[['Prepared papers', <span key="p" className="num">{f.papers} of {s.target} for a fair test</span>], ['Correct', <span key="a" className="num">{pct(f.accuracy)}{f.reviewed ? ` (${f.correct} of ${f.reviewed})` : ''}</span>], ['Found at all', <span key="c" className="num">{pct(f.coverage)}</span>], ['Time saved', f.timed ? <span key="t" className="num">{fmtNumber(f.saved ?? 0)} minutes on {f.timed} {f.timed === 1 ? 'paper' : 'papers'} ({fmtNumber(f.hand ?? 0)} by hand, {fmtNumber(f.assisted ?? 0)} with it)</span> : 'Not measured yet'], ['Problems missed', f.timed ? <span key="m" className="num">{f.missed}</span> : null], ['Without a source', f.timed ? <span key="u" className="num">{f.unsupported}</span> : null]]} /></div>) : <Empty>No document was prepared by a language model yet.</Empty>}</Section>;
}
