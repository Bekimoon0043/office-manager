import type { Metadata } from 'next';
import { notFound } from 'next/navigation';
import { fmtDate, fmtNumber } from '@/lib/format';
import { read } from '@/lib/core/queries';
import type { Definition, WorkshopChoices } from '@/lib/growth/types';
import { Buttons, Decision, Do, file, isOpen, many, rows, waitsFor } from '@/components/growth/shared';
import { DefinitionButton } from '@/components/growth/workshop';
import { History } from '@/components/decision';
import { DocRef, note, pick } from '@/components/engineering/shared';
import { day, isId, number, qty } from '@/components/stock/shared';
import { Badge, Empty, Facts, NextStep, Notice, PageHeader, Row, RowLink, Section, Split, StateBadge } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Product definition' };
const s = (v: string | number | null | undefined) => (v === null || v === undefined ? '' : String(v));

export default async function DefinitionPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const [d, c] = isId(id) ? await Promise.all([read<Definition | null>('get_workshop_definition', { p_id: id }), read<WorkshopChoices | null>('workshop_choices')]) : [null, null];
  if (!d) notFound();
  const { can } = d, base = { definition_id: d.id }, edit = can.edit && c;
  return (
    <>
      <PageHeader back={{ href: '/workshop?view=definitions', label: 'Definitions' }} kicker={<><span className="num">{d.ref}</span> · Definition</>} title={`${d.item}${d.variant ? ` ${d.variant}` : ''}, revision ${d.revision}`} state={<StateBadge kind="ws_definition" state={d.state} />} actions={c ? <>
        {can.edit ? <DefinitionButton c={c} d={d} /> : null}{can.revise ? <DefinitionButton c={c} d={d} copy /> : null}
        {can.withdraw ? <Do op="workshop.definition_withdraw" base={base} variant="danger" label="Withdraw" title="Withdraw this revision" description="New orders cannot use it. Orders in production are not changed." fields={[note('Why', true, 'reason')]} /> : null}</> : null} />
      {d.drawing_problem ? <Notice tone="danger" title="The drawing changed">{d.drawing_problem} Prepare a new revision before new work starts.</Notice> : null}
      {isOpen(d.approval) ? <NextStep text="Waiting for the technical decision." holder={waitsFor(d.approval)} />
        : can.edit ? d.blocks.length ? <NextStep mine text={d.blocks[0]}>{d.blocks.length > 1 ? <ul className="mt-1 list-disc pl-5 text-sm">{d.blocks.slice(1).map((x) => <li key={x}>{x}</li>)}</ul> : null}</NextStep> : <NextStep mine text="Complete. Send it to the technical authority."><Do op="workshop.definition_submit" base={base} variant="primary" label="Send for a decision" confirm="Send this definition for a decision? It cannot be edited while it waits." /></NextStep>
        : <NextStep idle text={d.state === 'approved' ? 'Approved. Orders can use it.' : d.state === 'withdrawn' ? 'Withdrawn. New orders cannot use it.' : 'Being prepared.'} holder={d.state === 'draft' ? d.owner_name : null} />}
      <Decision approval={d.approval} />
      <Split sideLabel="This definition" side={<>
        <Section title="Details"><Facts items={[['Item', <span key="i">{d.item} <span className="num text-muted">{d.item_ref}</span></span>], ['Counted in', d.unit], ['Drawing', <DocRef key="d" doc={d.drawing} />], ['Test instruction', d.test ? <DocRef key="t" doc={d.test} /> : null], ['Valid', <span key="v" className="num">{fmtDate(d.effective_from)}{d.effective_until ? ` to ${fmtDate(d.effective_until)}` : ''}</span>], ['Answers for it', d.owner_name]]} /></Section>
        {d.others.length ? <Section title="Other revisions" count={d.others.length}>{d.others.map((x) => <RowLink key={x.id} href={`/workshop/definitions/${x.id}`} refText={x.ref} title={`Revision ${x.revision}${x.variant ? `, ${x.variant}` : ''}`} right={<StateBadge kind="ws_definition" state={x.state} />} />)}</Section> : null}
        {d.orders.length ? <Section title="Orders with it" count={d.orders.length}>{d.orders.map((x) => <RowLink key={x.id} href={`/workshop/orders/${x.id}`} title={x.ref} meta={<span className="num">{qty(x.quantity, d.unit)}</span>} right={<StateBadge kind="ws_order" state={x.state} />} />)}</Section> : null}
        <Section title="History"><History events={d.history} /></Section>
      </>}>
        <Section title="Material for one unit" count={d.materials.length} action={edit ? <Do op="workshop.materials" size="sm" base={base} label={d.materials.length ? 'Change' : 'List the material'} title="Material for one finished unit" fields={[rows('lines', 'Material', [{ name: 'item_id', label: 'Item', options: c.items }, { name: 'quantity', label: 'Quantity', type: 'number' }, { name: 'unit', label: 'Unit' }, { name: 'conversion', label: 'Stock units in one of these units', type: 'number', optional: true }, { name: 'cut_length', label: 'Length of one piece', type: 'number', optional: true }, { name: 'allowance', label: 'Extra for loss, in stock units', type: 'number', optional: true }, { name: 'grade', label: 'Grade', optional: true }, { name: 'location_id', label: 'Usually from', options: c.places, optional: true }],
          { required: true, defaultRows: d.materials.length ? d.materials.map((m) => ({ item_id: m.item_id, quantity: s(m.quantity), unit: m.unit, conversion: s(m.conversion), cut_length: s(m.cut_length), allowance: s(m.allowance), grade: s(m.grade), location_id: s(m.location_id) })) : [{}] })]} /> : null}>
          {d.materials.length ? d.materials.map((m) => <Row key={m.id}>
            <p className="font-semibold">{m.item}, <span className="num">{qty(m.quantity, m.unit)}</span>{m.made ? <> <Badge tone="info">Made here</Badge></> : null}</p>
            <p className="num text-muted">{[m.item_ref, m.grade, m.cut_length ? `pieces of ${fmtNumber(m.cut_length)} ${m.unit}` : null, Number(m.allowance) ? `${fmtNumber(m.allowance, 4)} ${m.stock_unit} extra for loss` : null, m.conversion && Number(m.conversion) !== 1 ? `1 ${m.unit} is ${fmtNumber(m.conversion, 4)} ${m.stock_unit}` : null, m.place].filter(Boolean).join(' · ')}</p>
            {m.alternatives.map((a) => <div key={a.id} id={a.id} className="mt-2 rounded-md bg-sunken px-3 py-2"><p className="flex flex-wrap items-center gap-2"><span className="font-semibold">Substitute: {a.item}</span><StateBadge kind="ws_definition" state={a.state} /></p><p>{a.evaluation}</p><p className="text-muted">Limits: {a.restrictions} <span className="num">{fmtDate(a.starts_on)} to {fmtDate(a.ends_on)}</span></p></div>)}
            {can.alternative && c ? <Buttons><Do op="workshop.alternative" kit="alternative" size="sm" base={{ material_id: m.id }} label="Propose a substitute" title={`Substitute for ${m.item}`} description="The technical authority decides. A similar name proves nothing." fields={[pick('item_id', 'Other item', c.items.filter((x) => x.value !== m.item_id), { required: true }), number('conversion', 'How much of it replaces 1 of the original', 1), note('Comparison', true, 'evaluation'), note('Limits', true, 'restrictions'), file('document_id', 'Evaluation', { required: true }), day('starts_on', 'From', undefined, { required: true }), day('ends_on', 'Until', undefined, { required: true })]} /></Buttons> : null}
          </Row>) : <Empty>No material is listed.</Empty>}
          {d.cycle ? <Row><p className="font-semibold text-danger">{d.cycle}</p></Row> : null}
        </Section>
        <Section title="Operations" count={d.operations.length} action={edit ? <Do op="workshop.operations" kit="operations" size="sm" base={base} label={d.operations.length ? 'Change' : 'List the operations'} title="Operations in their order" fields={[rows('lines', 'Operations', [{ name: 'title', label: 'Operation' }, { name: 'center_id', label: 'Work center', options: c.centers, optional: true }, { name: 'capability', label: 'Or the skill it needs', optional: true }, { name: 'setup_minutes', label: 'Minutes to prepare', type: 'number', optional: true }, { name: 'run_minutes', label: 'Minutes for one unit', type: 'number' }, { name: 'after_seq', label: 'Only after operation number', type: 'number', optional: true }, { name: 'evidence', label: 'Evidence to attach', optional: true }, { name: 'hold_point', label: 'A reviewer must pass it', options: [{ value: 'yes', label: 'Yes' }], optional: true }],
          { required: true, defaultRows: d.operations.length ? d.operations.map((o) => ({ title: o.title, center_id: s(o.center_id), capability: s(o.capability), setup_minutes: s(o.setup_minutes), run_minutes: s(o.run_minutes), after_seq: s(o.after_seq), evidence: s(o.evidence), hold_point: o.hold_point ? 'yes' : '' })) : [{}] })]} /> : null}>
          {d.operations.length ? d.operations.map((o) => <Row key={o.id}><p className="font-semibold"><span className="num text-muted">{o.seq}.</span> {o.title} {o.hold_point ? <Badge tone="gold">Hold point</Badge> : null}</p><p className="num text-muted">{[o.center ?? o.capability, `${fmtNumber(o.setup_minutes) || 0} min to prepare`, `${fmtNumber(o.run_minutes)} min for one`, o.after_seq ? `after ${o.after_seq}` : null].filter(Boolean).join(' · ')}</p>{o.evidence ? <p>Evidence: {o.evidence}</p> : null}</Row>) : <Empty>No operation is listed.</Empty>}
        </Section>
        <Section title="Checks before acceptance" count={d.checks.length} action={edit ? <Do op="workshop.checks" kit="checks" size="sm" base={base} label={d.checks.length ? 'Change' : 'List the checks'} title="Checks before acceptance" fields={[rows('lines', 'Checks', [{ name: 'title', label: 'Check' }, { name: 'method', label: 'How', optional: true }, { name: 'rule', label: 'Rule for passing' }, { name: 'unit', label: 'Unit', optional: true }, { name: 'low', label: 'Lowest value', type: 'number', optional: true }, { name: 'high', label: 'Highest value', type: 'number', optional: true }, { name: 'sample', label: 'How many', optional: true }, { name: 'reviewer_id', label: 'Reviewer', options: c.reviewers }, { name: 'failure', label: 'If it fails', optional: true }],
          { required: true, defaultRows: d.checks.length ? d.checks.map((x) => ({ title: x.title, method: s(x.method), rule: s(x.rule), unit: s(x.unit), low: s(x.low), high: s(x.high), sample: s(x.sample), reviewer_id: s(x.reviewer_id), failure: s(x.failure) })) : [{}] })]} /> : null}>
          {d.checks.length ? d.checks.map((x) => <Row key={x.id}><p className="font-semibold">{x.title}</p><p>{x.rule}{x.low !== null || x.high !== null ? <span className="num"> ({[x.low !== null ? `from ${fmtNumber(x.low, 4) || 0}` : null, x.high !== null ? `to ${fmtNumber(x.high, 4) || 0}` : null].filter(Boolean).join(' ')} {x.unit})</span> : null}</p><p className="text-muted">{[x.method, x.sample, x.reviewer_name, x.failure].filter(Boolean).join(' · ')}</p></Row>) : <Empty>No check is listed.</Empty>}
        </Section>
        <Section title="Tools" count={d.tools.length} action={edit ? <Do op="workshop.tools" size="sm" base={base} label="Choose tools" title="Tools for this product" fields={[many('item_ids', 'Tools', c.items, { defaultValue: d.tools.map((x) => x.id) })]} /> : null}>{d.tools.length ? <Row>{d.tools.map((x) => x.item).join(', ')}</Row> : <Empty>No special tool is needed.</Empty>}</Section>
      </Split>
    </>
  );
}
