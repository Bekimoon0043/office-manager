import type { Metadata } from 'next';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDate, fmtDateTime, toLocalInput } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { choose } from '@/lib/stock';
import { SEVERITY, SEVERITY_SHORT, type DefectPage } from '@/lib/rollout';
import { Action } from '@/components/action';
import { check, moment, person } from '@/components/contracts/shared';
import { History } from '@/components/decision';
import { LINK, note, pick, text } from '@/components/engineering/shared';
import { day, isId } from '@/components/stock/shared';
import { DefectRow } from '@/components/rollout/parts';
import { Badge, Facts, NextStep, PageHeader, Section, Split, StateBadge } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Problem' };

export default async function ProblemPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params, x = isId(id) ? await read<DefectPage | null>('get_release_defect', { p_id: id }) : null;
  if (!x) notFound();
  const { defect: d, release: r, can } = x, base = { defect_id: d.id }, hard = ['S1', 'S2'].includes(d.severity), settled = ['closed', 'joined', 'accepted'].includes(d.state);
  return (
    <>
      <PageHeader back={{ href: `/rollout/${r.id}?view=problems`, label: r.title }} kicker={<><span className="num">{d.ref}</span> · Problem of the release</>} title={d.title} state={<><StateBadge kind="ro_defect" state={d.state} /><Badge tone={hard ? 'danger' : 'neutral'}>{SEVERITY_SHORT[d.severity]}</Badge></>} />
      <NextStep mine={(can.fix && !settled) || can.retest} idle={settled} holder={d.state === 'fixed' ? d.verifier : d.owner}
        text={d.state === 'open' ? (hard ? 'Stop the affected work, repair the cause and correct the records it touched.' : 'Repair it, or let management accept it for a time.') : d.state === 'fixed' ? 'Run the original path, a neighboring one and an attempt without permission.' : d.state === 'accepted' ? `Accepted until ${fmtDate(d.accepted_until)}. Meanwhile: ${d.workaround}` : d.state === 'joined' ? 'This is the same as another problem.' : 'Repaired and tested again.'}>
        {can.fix ? <Action label="Record the repair" variant="primary" operation="rollout.fix" base={base} fields={[text('fix_build', 'Software version with the repair', '', { required: true, help: `The release now names ${r.build}.` }), note('What was changed', true, 'fix_note'), note('What was done with the records already touched', true, 'recovered'), person('verifier_id', 'Who tests it again', '', { help: 'Not yourself.' })]} /> : null}
        {can.retest ? <><Action label="It works" variant="primary" operation="rollout.retest" base={{ ...base, accept: true }} fields={[check('original', 'The original path works'), check('neighbour', 'A neighboring path works'), check('denied', 'An attempt without permission is refused'), note('What you ran and saw')]} /><Action label="It still fails" operation="rollout.retest" base={{ ...base, accept: false }} fields={[note('What happened')]} /></> : null}
        {can.install ? <Action label="The repair is installed" variant={can.retest ? 'secondary' : 'primary'} operation="rollout.install" base={base} description={`The release then names ${d.fix_build} instead of ${r.build}. The repair is tested again after that.`} fields={[note('What was installed, when and by whom', true, 'reason')]} /> : null}
        {can.tester ? <Action label="Another tester" operation="rollout.tester" base={base} fields={[person('verifier_id', 'Who tests it again', '', { help: 'Not the person who repaired it.' }), note('Reason', true, 'reason')]} /> : null}
        {can.accept ? <Action label="Accept it for a time" operation="rollout.accept_risk" base={base} description="It opens again on its own after the end date." fields={[note('How people work around it', true, 'workaround'), day('until', 'Until', '', { required: true })]} /> : null}
        {can.regrade ? <Action label="Change class, owner or date" operation="rollout.regrade" base={base} fields={[pick('severity', 'How severe', choose(SEVERITY), { required: true, defaultValue: d.severity }), person('owner_id', 'Owner', d.owner_id), moment('next_review_at', 'Next review', { defaultValue: toLocalInput(d.next_review_at) }), note('Reason', true, 'reason')]} /> : null}
        {can.join && x.others.length ? <Action label="It is the same as another" operation="rollout.same" base={base} redirectTo="/rollout/problems/{defect_id}" fields={[pick('same_as_id', 'Problem', x.others, { required: true })]} /> : null}
      </NextStep>
      <Split sideLabel="About this problem" side={<>
        <Section title="Details"><Facts items={[['Found in', <span key="b" className="num">{d.found_build}</span>], ['Reported by', <span key="r">{d.reporter}, <span className="num">{fmtDateTime(d.reported_at)}</span></span>], ['Owner', d.owner], ['Next review', settled ? null : <span key="n" className="num">{fmtDateTime(d.next_review_at)}</span>], ['Test', x.test ? <Link key="t" className={LINK} href={`/rollout/tests/${x.test.id}`}>{x.test.title}, attempt {x.test.attempt}</Link> : null], ['Same as', d.same_as ? <Link key="s" className={LINK} href={`/rollout/problems/${d.same_as.id}`}>{d.same_as.ref}</Link> : null]]} /></Section>
        {x.history.length ? <Section title="History"><History events={x.history} /></Section> : null}
      </>}>
        <Section title="What was found"><Facts items={[['Affected', d.affected], ['Signed in as', d.role_used], ['Expected', d.expected], ['Happened', d.actual], ['What it means', d.impact], ['Proof', d.evidence]]} /></Section>
        {d.fix_note ? <Section title="Repair"><Facts items={[['Version', <span key="v" className="num">{d.fix_build}</span>], ['Changed', d.fix_note], ['Touched records', d.recovered], ['Repaired by', <span key="f">{d.fixer}, <span className="num">{fmtDateTime(d.fixed_at)}</span></span>], ['Tested again', d.retest_note ? `${d.verifier}: ${d.retest_note}` : d.verifier ? `With ${d.verifier}` : null]]} /></Section> : null}
        {d.acceptor ? <Section title="Accepted for a time"><Facts items={[['By', d.acceptor], ['Until', <span key="u" className="num">{fmtDate(d.accepted_until)}</span>], ['Meanwhile', d.workaround]]} /></Section> : null}
        {x.joined.length ? <Section title="Same problem, reported again" count={x.joined.length}>{x.joined.map((j) => <DefectRow key={j.id} d={j} />)}</Section> : null}
      </Split>
    </>
  );
}
