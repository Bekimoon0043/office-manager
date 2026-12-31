import type { Metadata } from 'next';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDate, fmtDateTime } from '@/lib/format';
import { read } from '@/lib/core/queries';
import type { GrowthHome, GrowthUnit } from '@/lib/growth/types';
import { UNIT_KIND } from '@/lib/growth/words';
import { Buttons, Decision, Do, file, isOpen, waitsFor } from '@/components/growth/shared';
import { UnitButton } from '@/components/growth/unit-form';
import { CapacityTable } from '@/components/growth/capacity';
import { moment, person } from '@/components/contracts/shared';
import { History } from '@/components/decision';
import { DocRef, LINK, note, pick } from '@/components/engineering/shared';
import { choices, day, isId } from '@/components/stock/shared';
import { Badge, Empty, Facts, NextStep, PageHeader, Row, RowLink, Section, Split, StateBadge } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Place or unit' };

export default async function GrowthUnitPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const u = isId(id) ? await read<GrowthUnit | null>('get_growth_unit', { p_id: id }) : null;
  if (!u) notFound();
  const { can } = u, [places, home] = can.manage ? await Promise.all([choices('places'), read<GrowthHome | null>('growth_home')]) : [[], null];
  const open = u.steps.filter((s) => s.state !== 'checked'), mine = u.steps.filter((s) => s.can_do || s.can_check), base = { unit_id: u.id };
  return (
    <>
      <PageHeader back={{ href: '/growth#units', label: 'Places and units' }} kicker={<><span className="num">{u.ref}</span> · {UNIT_KIND[u.kind]}</>} title={u.name} state={<StateBadge kind="ex_unit" state={u.state} />} actions={<>
        {can.manage ? <UnitButton u={u} places={places} units={home?.units ?? []} /> : null}
        {can.manage && ['location', 'business_unit', 'company'].includes(u.kind) ? <Do op="growth.route" base={base} label="Change who decides here" title="Technical and financial authority of this unit" description="The change needs its own approval before it takes effect." fields={[person('tec_holder_id', 'Technical authority'), person('fin_holder_id', 'Financial authority'), note('Why', true, 'reason'), moment('starts_at', 'From'), moment('ends_at', 'Until', { required: false })]} /> : null}
        {can.manage ? <Do op="growth.close" base={base} variant="danger" label="Close it" title={`Close ${u.name}`} description="Work here must be finished first. The records stay." fields={[note('Why', true, 'reason')]} /> : null}
      </>} />
      {isOpen(u.approval) ? <NextStep text="Waiting for the decision to open it." holder={waitsFor(u.approval)} />
        : mine.length ? <NextStep mine text={`${mine[0].can_check ? 'Check' : 'Finish'}: ${mine[0].title}.`}><a className={LINK} href={`#${mine[0].id}`}>Go to the step</a></NextStep>
        : u.state === 'open' ? <NextStep idle text={`Open${u.opened_at ? ` since ${fmtDate(u.opened_at)}` : ''}.`} />
        : u.state === 'closed' ? <NextStep idle text="Closed. The records stay readable." />
        : open.length ? <NextStep text={`${open.length} setup ${open.length === 1 ? 'step is' : 'steps are'} open. Next: ${open[0].title}.`} holder={open[0].owner_name ?? u.lead_name} />
        : <NextStep mine={can.manage} holder={can.manage ? null : 'management'} text="Every setup step is checked. It can open.">{can.manage ? <Do op="growth.open" base={base} variant="primary" label="Open it" confirm={`Open ${u.name}? Work can then be recorded here.`} /> : null}</NextStep>}
      <Decision approval={u.approval} title="Decision to open it" />
      <Split sideLabel="This unit" side={<>
        <Section title="Details"><Facts items={[['Purpose', u.purpose], ['Lead', u.lead_name], ['Alternate', u.alternate_name], ['Part of', u.parent ? <Link key="p" className={LINK} href={`/growth/units/${u.parent.id}`}>{u.parent.name}</Link> : null], ['Place in Stock', u.place ? <Link key="s" className={LINK} href={`/stock/places/${u.place.id}`}>{u.place.name}</Link> : null], ['It can do', u.capability], ['Shift', u.shift_minutes ? `${u.shift_starts?.slice(0, 5)}, ${u.shift_minutes} minutes` : null], ['Finance books it as', u.finance_map], ['Reports to', u.reporting], ['May decide alone', u.limits]]} /></Section>
        <Section title="Who decides here"><Facts items={[['Technical', u.routing.tec ?? 'Nobody'], ['Financial', u.routing.fin ?? 'Nobody'], ['Source', u.routing.own ? 'Named for this unit' : 'The company authorities']]} /></Section>
        <Section title="History"><History events={u.history} /></Section>
      </>}>
        {u.steps.length ? <Section title="Setup steps" count={open.length}>{u.steps.map((s) => (
          <div key={s.id} id={s.id}><Row emphasis={s.can_do || s.can_check}>
            <div className="flex flex-wrap items-start justify-between gap-2"><p className="font-semibold">{s.title}</p><StateBadge kind="ex_step" state={s.state} /></div>
            <p className="text-muted">{s.owner_name ?? 'Nobody is named'}{s.due_on ? <span className="num">, by {fmtDate(s.due_on)}</span> : null}{s.by_finance ? ', checked by Finance' : ''}</p>
            {s.note ? <p className="mt-1">{s.note}{s.done_by_name ? ` (${s.done_by_name})` : ''}</p> : null}{s.check_note ? <p className="mt-1 text-muted">{s.checked_by_name}: {s.check_note}</p> : null}<DocRef doc={s.document} />
            <Buttons>
              {s.can_do ? <Do op="growth.step" size="sm" variant="primary" base={{ step_id: s.id }} label="Record it" title={s.title} fields={[note('What is ready'), file('document_id', 'Evidence')]} /> : null}
              {s.can_check ? <Do op="growth.check" size="sm" variant="primary" base={{ step_id: s.id }} label="Check it" title={`Check: ${s.title}`} fields={[pick('outcome', 'Result', [{ value: 'accept', label: 'It is ready' }, { value: 'return', label: 'Something is missing' }], { required: true }), note('Note', false)]} /> : null}
              {can.assign && s.state !== 'checked' ? <Do op="growth.assign" size="sm" base={{ step_id: s.id }} label={s.owner_name ? 'Give it to somebody else' : 'Name a person'} title={s.title} fields={[person('owner_id', 'Who does it', s.owner_id), day('due_on', 'By', s.due_on, { required: true })]} /> : null}
            </Buttons>
          </Row></div>))}</Section> : null}
        {u.days ? <Section title="The next seven days"><CapacityTable days={u.days} /></Section> : null}
        {u.kind === 'work_center' ? <Section title="Times it is closed" count={u.downtimes.length} action={can.down ? <Do op="workshop.downtime" size="sm" base={{ center_id: u.id }} label="Record a closed time" title="Closed time" description="Bookings in this time must move first." fields={[moment('starts_at', 'From'), moment('ends_at', 'Until'), note('Why', true, 'reason')]} /> : null}>
          {u.downtimes.length ? u.downtimes.map((x) => <Row key={x.id}><p className="num font-semibold">{fmtDateTime(x.starts_at)} to {fmtDateTime(x.ends_at)}</p><p>{x.reason}</p>{can.down ? <Buttons><Do op="workshop.downtime" size="sm" base={{ downtime_id: x.id }} label="Remove" confirm="Remove this closed time?" /></Buttons> : null}</Row>) : <Empty>No closed time is planned.</Empty>}</Section> : null}
        {u.children.length ? <Section title="Work centers here" count={u.children.length}>{u.children.map((c) => <RowLink key={c.id} href={`/growth/units/${c.id}`} title={c.name} meta={c.capability ? <span>{c.capability}</span> : null} right={<StateBadge kind="ex_unit" state={c.state} />} />)}</Section> : null}
        {u.kind === 'company' ? <Section title="Separate company"><Row><Badge tone="gold">Two managers decide</Badge><p className="mt-2">Access, books and records of a separate company stay apart from this one. The setup steps show what must be ready before it opens.</p></Row></Section> : null}
      </Split>
    </>
  );
}
