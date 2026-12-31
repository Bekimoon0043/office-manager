import type { Metadata } from 'next';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDateTime, toLocalInput } from '@/lib/format';
import { read } from '@/lib/core/queries';
import type { Product, ProductRelease } from '@/lib/growth/types';
import { GROUP, POINTS, RESULT, options } from '@/lib/growth/words';
import { Buttons, Decision, Do, file, isOpen, waitsFor } from '@/components/growth/shared';
import { ReleaseButton } from '@/components/growth/products';
import { check, moment } from '@/components/contracts/shared';
import { History } from '@/components/decision';
import { DocRef, LINK, note, pick, text } from '@/components/engineering/shared';
import { isId } from '@/components/stock/shared';
import { Meters } from '@/components/buying/meters';
import { Badge, Facts, NextStep, Notice, PageHeader, Row, RowLink, Section, Split, StateBadge } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Software release' };

export default async function ReleasePage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const r = isId(id) ? await read<ProductRelease | null>('get_product_release', { p_id: id }) : null;
  if (!r) notFound();
  const { can, figures: f } = r, base = { release_id: r.id }, p = can.edit ? await read<Product | null>('get_product', { p_id: r.product_id }) : null, groups = [...new Set(r.targets.map((t) => t.group_no))], todo = r.targets.filter((t) => t.group_no <= r.open_group && t.attempts[0]?.outcome !== 'succeeded');
  const checked = Boolean(r.checks), good = checked && r.points.every((k) => r.checks?.[k] === 'pass'), further = groups.some((g) => g > r.open_group), verify = can.verify && r.state !== 'reassess';
  return (
    <>
      <PageHeader back={{ href: `/products/${r.product_id}?view=builds`, label: r.product }} kicker={<><span className="num">{r.ref}</span> · Software release</>} title={`${r.product} ${r.build.version}`} state={<><StateBadge kind="sw_release" state={r.state} /><Badge>Revision {r.revision}</Badge></>} actions={<>
        {can.edit && p ? <ReleaseButton builds={[]} lists={p} r={r} /> : null}
        {can.group ? <Do op="software.group" base={base} label="Decide on the next group" title="Decide on the next group" fields={[pick('decision', 'Decision', options(GROUP, r.state === 'paused' ? ['resume', 'close'] : [...(further ? ['expand'] : []), 'pause', 'close']), { required: true }), note('Why', true, 'reason')]} /> : null}</>} />
      {!r.artifact_same ? <Notice tone="danger" title="The file changed after this release was prepared">It must be assessed again before anybody installs it.</Notice> : null}
      {f.blocking ? <Notice tone="danger" title="Earlier work does not open">{f.blocking} {f.blocking === 1 ? 'installation' : 'installations'} cannot open saved work. Restore the earlier build first. No further group can open.</Notice> : null}
      {isOpen(r.approval) ? <NextStep text="Waiting for a decision." holder={waitsFor(r.approval)} />
        : r.state === 'reassess' ? <NextStep mine={can.edit} holder={can.edit ? null : r.created_by_name} text="The file changed. Prepare the release again with the new file, then have it checked." />
        : verify && !checked ? <NextStep mine text="Check the build with the same file and the test data." />
        : ['draft', 'returned'].includes(r.state) ? checked ? <NextStep mine={can.edit} holder={can.edit ? null : r.created_by_name} text={good ? 'The build passed every check. Send it for a decision.' : 'A check failed. Prepare a corrected build.'}>{can.edit && good ? <Do op="software.submit" base={base} variant="primary" label="Send for a decision" confirm="Send this release for a decision?" /> : null}</NextStep> : <NextStep text="The build must be checked first." holder={r.reviewer_name} />
        : r.state === 'approved' ? todo.length ? <NextStep mine={can.deploy} text={`${todo.length} ${todo.length === 1 ? 'installation' : 'installations'} left in group ${r.open_group}.`} holder={r.operator_name} /> : <NextStep mine={can.group} text={further ? `Group ${r.open_group} is installed. Decide on the next group.` : 'Everything is installed. Close the release after the time to watch it.'} />
        : r.state === 'paused' && f.blocking && can.recover ? <NextStep mine text="Restore the earlier build where saved work does not open."><a className={LINK} href="#installations">Go to the installations</a></NextStep>
        : <NextStep idle={r.state === 'closed'} text={r.state === 'paused' ? 'Paused. Nobody may install it now.' : 'Closed.'} />}
      <Decision approval={r.approval} />
      <Split sideLabel="This release" side={<>
        <Section title="Details"><Facts items={[['For', r.audience], ['Changes', r.changes], ['Test data', r.test_data], ['Install between', <span key="w" className="num">{fmtDateTime(r.window_from)} and {fmtDateTime(r.window_to)}</span>], ['Watch until', <span key="o" className="num">{fmtDateTime(r.observe_until)}</span>], ['Installs', r.operator_name], ['Reviews', r.reviewer_name], ['Mark of the file', <span key="a" className="num text-xs break-all">{r.artifact}</span>], ['Way back', <span key="b">{r.build.rollback?.version ?? 'No earlier build'}{r.build.rollback_note ? `. ${r.build.rollback_note}` : ''}</span>], ['Known limits', r.build.limitations], ['Tests', r.build.tests]]} /></Section>
        {r.groups.length ? <Section title="Decisions on groups">{r.groups.map((g) => <Row key={g.id}><p className="font-semibold">{GROUP[g.decision] ?? g.decision}{g.group_no ? ` (group ${g.group_no})` : ''}</p><p>{g.reason}</p><p className="num text-muted">{g.by_name}, {fmtDateTime(g.at)}</p></Row>)}</Section> : null}
        {r.incidents.length ? <Section title="Incidents" count={r.incidents.length}>{r.incidents.map((i) => <RowLink key={i.id} href={`/products/incidents/${i.id}`} refText={i.ref} title={i.title} right={<StateBadge kind="cu_incident" state={i.state} />} />)}</Section> : null}
        <Section title="History"><History events={r.history} /></Section></>}>
        <Section title="Checks of the build" action={verify ? <Do op="software.verify" size="sm" variant={checked ? undefined : 'primary'} base={base} label={checked ? 'Check again' : 'Record the check'} title="Check the build" description="Use a clean computer and the file with the mark below." fields={[text('artifact', 'Mark of the file you tested (SHA-256)', '', { required: true }), ...r.points.map((k) => pick(k, POINTS[k] ?? k, options(RESULT, ['pass', 'fail']), { required: true })), note('What you did and saw'), file('document_id', 'Test record')]} /> : null}>
          <Row><ul className="grid gap-1.5 sm:grid-cols-2">{r.points.map((k) => <li key={k} className="flex items-center justify-between gap-3"><span>{POINTS[k] ?? k}</span><Badge tone={r.checks?.[k] === 'pass' ? 'ok' : r.checks?.[k] === 'fail' ? 'danger' : 'neutral'}>{r.checks?.[k] ? RESULT[r.checks[k]] : 'Not checked'}</Badge></li>)}</ul>{r.checked_at ? <p className="num mt-2 text-muted">{r.reviewer_name}, {fmtDateTime(r.checked_at)}</p> : null}{r.note ? <p className="mt-1">{r.note}</p> : null}<DocRef doc={r.document} /></Row></Section>
        <Section id="installations" title="Installations" count={f.planned}>
          <Row><Meters whole={f.planned} items={[{ label: 'Installed', value: f.succeeded, text: `${f.succeeded} of ${f.planned}` }]} /><p className="num mt-2 text-muted">{f.failed} failed, {f.pending} pending. {f.attempted ? `${Math.round((f.succeeded / f.attempted) * 100)}% of the ${f.attempted} tried installations succeeded.` : 'No eligible records for a success rate.'}</p></Row>
          {r.targets.map((t) => { const last = t.attempts[0], open = t.group_no <= r.open_group; return <Row key={t.id} emphasis={Boolean(last?.blocks_reopening) && !t.recoveries.length}>
            <div className="flex flex-wrap justify-between gap-2"><p className="font-semibold">{t.name} <span className="num font-normal text-muted">group {t.group_no}</span></p><Badge tone={last?.outcome === 'succeeded' ? 'ok' : last?.outcome === 'failed' ? 'danger' : 'neutral'}>{last ? (last.outcome === 'succeeded' ? 'Installed' : 'Failed') : open ? 'Pending' : 'Not opened yet'}</Badge></div>
            {t.attempts.map((a) => <p key={a.id}><span className="num text-muted">{fmtDateTime(a.at)}, attempt {a.attempt}, {a.by_name}:</span> {a.report}{a.blocks_reopening ? <strong className="text-danger"> Saved work does not open.</strong> : null}</p>)}
            {t.recoveries.map((c) => <p key={c.id} className="text-ok">Restored to {c.version}. {c.opened_file} was opened{c.files_kept ? ', files were kept' : ''}. Confirmed by {c.confirmed_by}. {c.note}</p>)}
            <Buttons>{can.deploy && open && last?.outcome !== 'succeeded' ? <Do op="software.deploy" size="sm" variant="primary" base={{ target_id: t.id }} label={last ? 'Try again' : 'Record the installation'} title={t.name} fields={[pick('outcome', 'Result', [{ value: 'succeeded', label: 'It works' }, { value: 'failed', label: 'It failed' }], { required: true }), text('artifact', 'Mark of the installed file (SHA-256)', '', { required: true }), { ...text('version', 'Version that is shown', r.build.version, { required: true }), showIf: { field: 'outcome', equals: 'succeeded' } }, note('What happened', true, 'report'), { ...check('blocks_reopening', 'Saved work does not open any more'), showIf: { field: 'outcome', equals: 'failed' } }, moment('at', 'When', { defaultValue: toLocalInput(new Date()) })]} /> : null}
              {can.recover && last && r.builds.length ? <Do op="software.recover" size="sm" variant={last.blocks_reopening ? 'primary' : 'quiet'} kit="recover" base={{ target_id: t.id }} label="Restore the earlier build" title={`Restore ${t.name}`} fields={[pick('build_id', 'Build', r.builds, { required: true, defaultValue: r.build.rollback?.id ?? '' }), check('files_kept', 'The files of the user were kept'), check('reopened', 'Saved work opens again'), text('opened_file', 'File that was opened', '', { required: true }), text('confirmed_by', 'Confirmed by', '', { required: true }), note('What was done')]} /> : null}</Buttons></Row>; })}</Section>
        <p className="text-sm"><Link className={LINK} href="/growth/templates/X08">Form X08, Product release group</Link></p>
      </Split>
    </>
  );
}
