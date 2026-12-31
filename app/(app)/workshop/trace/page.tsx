import type { Metadata } from 'next';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDateTime } from '@/lib/format';
import { read } from '@/lib/core/queries';
import type { Place, Trace } from '@/lib/growth/types';
import { RESULT } from '@/lib/growth/words';
import { Buttons, Do, file } from '@/components/growth/shared';
import { DocRef, LINK, note } from '@/components/engineering/shared';
import { isId, qty } from '@/components/stock/shared';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/form';
import { Badge, Empty, Facts, NextStep, PageHeader, Row, RowLink, Section, StateBadge } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Trace a lot' };

function Where({ rows, unit }: { rows: Place[]; unit: string }) {
  if (!rows.length) return <span>Used up or gone</span>;
  return <>{rows.map((w, i) => <span key={i} className="flex flex-wrap items-center gap-2"><StateBadge kind="stock_status" state={w.status} /><span className="num">{qty(w.quantity, unit)}</span>{[w.place, w.project, w.position].filter(Boolean).join(', ')}</span>)}</>;
}

export default async function TracePage({ searchParams }: { searchParams: Promise<{ q?: string; question?: string }> }) {
  const sp = await searchParams, q = (sp.q ?? '').trim().slice(0, 80), ask = sp.question && isId(sp.question) ? sp.question : null;
  const t = await read<Trace | null>('workshop_trace', { p_q: q || null, p_question: ask });
  if (!t) notFound();
  const x = t.question, mine = x?.impacts.filter((i) => i.mine) ?? [], left = x?.impacts.filter((i) => !i.settled_at) ?? [];
  return (
    <>
      <PageHeader back={{ href: '/workshop', label: 'Workshop' }} title="Trace a lot" kicker="Workshop"><p className="max-w-3xl text-sm text-muted">Follow a lot to every unit that contains it, or a unit back to its material and tests.</p></PageHeader>
      <form className="mb-5 flex max-w-3xl gap-2" action="/workshop/trace" method="get" role="search">
        <label htmlFor="q" className="sr-only">Lot or serial number</label><Input id="q" name="q" type="search" defaultValue={q || (t.found ? t.serial ?? t.lot ?? t.ref : '')} placeholder="Lot or serial number" className="min-h-12 flex-1 text-base" /><Button type="submit" variant="primary" className="min-h-12">Trace</Button>
      </form>
      {!t.found ? <>
        {q ? <Section className="mb-5"><Empty>Nothing has the number {q}. Enter it as it is on the label.</Empty></Section> : null}
        <Section title="Questioned lots" count={t.questions.length}>{t.questions.length ? t.questions.map((k) => <RowLink key={k.id} href={`/workshop/trace?question=${k.id}`} title={k.reason} refText={k.ref} right={<Badge tone={k.closed_at ? 'ok' : 'danger'}>{k.closed_at ? 'Settled' : 'Open'}</Badge>} />) : <Empty>No lot is questioned.</Empty>}</Section>
      </> : <>
        {x && !x.closed_at ? mine.length ? <NextStep mine text={`Say what this lot means for ${mine[0].project ?? mine[0].order}.`}><a className={LINK} href="#question">Answer below</a></NextStep> : left.length ? <NextStep text={`${left.length} ${left.length === 1 ? 'answer is' : 'answers are'} missing.`} holder={left.map((i) => i.owner_name).join(', ')} /> : <NextStep mine={t.can_close} text="Every answer is in. A reviewer closes the question." /> : null}
        <Section title={`${t.item}, ${t.serial ?? t.lot ?? t.ref}`} className="mb-5" action={t.can_question && !(x && !x.closed_at) ? <Do op="workshop.question" kit="question" size="sm" base={{ batch_id: t.batch_id }} label="Question this lot" title="Question this lot" description="What is left of it is held, and every unit that contains it. Each project owner is asked." fields={[note('What is wrong', true, 'reason'), file('document_id', 'Evidence')]} /> : null}>
          <Facts items={[['Reference', <span key="r" className="num">{t.ref}</span>], ['Serial number', t.serial], ['Lot', t.lot], ['Now', <Where key="w" rows={t.where} unit={t.unit} />]]} /></Section>
        {x ? <Section id="question" title="Question" className="mb-5" action={<Badge tone={x.closed_at ? 'ok' : 'danger'}>{x.closed_at ? 'Settled' : 'Open'}</Badge>}>
          <Row><p className="font-semibold">{x.reason}</p><p className="text-muted">{x.ref}, {x.opened_by_name}, {fmtDateTime(x.opened_at)}</p><DocRef doc={x.document ?? null} />{x.outcome ? <p className="mt-1">Settled: {x.outcome}</p> : null}{t.can_close && !x.closed_at ? <Buttons><Do op="workshop.question" size="sm" variant="primary" base={{ question_id: x.id }} label="Close the question" title="Close the question" fields={[note('What was found', true, 'outcome')]} disabledReason={left.length ? 'Every answer must be in first.' : null} /></Buttons> : null}</Row>
          {x.impacts.map((i) => <Row key={i.id} emphasis={i.mine}><div className="flex flex-wrap justify-between gap-2"><p className="font-semibold">{i.project ?? 'Company stock'}, {i.order}: {i.unit_ids.length} {i.unit_ids.length === 1 ? 'unit' : 'units'}</p><Badge tone={i.settled_at ? 'ok' : 'warn'}>{i.settled_at ? 'Answered' : 'Waiting'}</Badge></div><p className="text-muted">{i.owner_name}</p>{i.outcome ? <p>{i.outcome}</p> : null}{i.mine ? <Buttons><Do op="workshop.impact" kit="impact" size="sm" variant="primary" base={{ impact_id: i.id }} label="Answer" title="What it means for your work" fields={[note('What was checked and decided', true, 'outcome')]} /></Buttons> : null}</Row>)}
        </Section> : null}
        {t.made ? <Section title="Where it came from" className="mb-5" action={<Link className={`${LINK} text-sm`} href={`/workshop/orders/${t.made.order_id}`}>{t.made.order}</Link>}>
          <Facts items={[['Unit', <span key="n" className="num">{t.made.no}</span>], ['Definition', `Revision ${t.made.revision}`], ['Accepted', fmtDateTime(t.made.accepted_at)]]} />
          {t.made.materials.map((m, i) => <Row key={`m${i}`}>{m.item}, <span className="num">{qty(m.quantity, m.unit)}</span>, from <Link className={LINK} href={`/workshop/trace?q=${encodeURIComponent(m.lot)}`}>{m.lot}</Link> <span className="num text-muted">{m.issue}</span></Row>)}
          {t.made.work.map((w, i) => <Row key={`w${i}`}>{w.kind === 'rework' ? 'Rework' : 'Work'}: {w.step}, {w.by} <span className="num text-muted">{fmtDateTime(w.at)}</span></Row>)}
          {t.made.inspections.map((w) => <Row key={`i${w.attempt}`}>Inspection {w.attempt}: <span className="font-semibold">{RESULT[w.result]}</span>, {w.by} <span className="num text-muted">{fmtDateTime(w.at)}</span></Row>)}
        </Section> : null}
        <Section title="Units that contain it" count={t.reaches.length}>{t.reaches.length ? t.reaches.map((r) => <RowLink key={r.unit_id} href={r.serial ? `/workshop/trace?q=${encodeURIComponent(r.serial)}` : `/workshop/orders/${r.order_id}?view=units`} refText={r.order} title={r.serial ?? `Unit ${r.no}`} meta={<><span className="num">{qty(r.quantity, t.unit)}</span>{r.where.length ? <Where rows={r.where} unit="" /> : null}</>} right={<StateBadge kind="ws_unit" state={r.state} />} />) : <Empty>No unit made here contains it.</Empty>}</Section>
      </>}
    </>
  );
}
