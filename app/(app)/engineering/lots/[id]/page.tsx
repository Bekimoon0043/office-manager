import Link from 'next/link';
import { notFound } from 'next/navigation';
import { projectChoices } from '@/lib/data';
import { fmtDate, fmtDateTime, fmtNumber, todayInCompanyTz } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { WORKSHOPS, type LotDetail } from '@/lib/engineering';
import { Expandable } from '@/components/motion/expandable';
import { Meter } from '@/components/projects/parts';
import { RecordStep } from '@/components/engineering/record';
import { Action } from '@/components/action';
import { History } from '@/components/decision';
import { lotFields } from '@/components/engineering/materials';
import { Blockers, DefectRow, DocRef, Impacts, InspectionRow, LINK, note, QuantityLine, ReportDefect, RequestInspection, text, upload } from '@/components/engineering/shared';
import { ProjectLink } from '@/components/project-link';
import { Badge, Empty, Facts, PageHeader, Section, Split, StateBadge } from '@/components/ui/display';

export const metadata = { title: 'Production lot' };

export default async function LotPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = /^[0-9a-f-]{36}$/i.test(id) ? await read<LotDetail | null>('get_lot', { p_id: id }) : null;
  if (!d) notFound();
  const { lot: o, can } = d;
  const choices = await projectChoices(d.project.id);
  const mayRelease = o.state === 'planned' && (can.manager || can.checker) && o.created_by !== can.me;
  const live = o.state === 'producing' || o.state === 'complete';
  const factory = d.checks.filter((c) => c.stage === 'factory'), site = d.checks.filter((c) => c.stage === 'receiving');
  const base = { lot_id: o.id };
  const report = live && o.responsible_id === can.me && can.member && o.state === 'producing', release = mayRelease && !d.blockers.length;
  const text1 = release ? 'Release this lot for production.' : report ? 'Record the next report from the maker.' : o.state === 'planned' ? (d.blockers.length ? 'Production cannot be released yet.' : 'Ready to release. Someone other than the person who entered it releases production.')
    : o.state === 'producing' ? 'In production. Record each report from the maker, then ask for the factory check.' : o.state === 'complete' ? 'The maker reported the full quantity. Only accepted units may be fitted.' : 'This lot was cancelled.';
  return (
    <>
      <div><PageHeader back={{ href: `/projects/${d.project.id}/engineering?view=materials`, label: 'Materials' }} kicker={<><span className="num">{o.ref}</span> · {o.package}</>} title={o.name} state={<StateBadge kind="lot" state={o.state} />} /></div>
      <RecordStep text={text1} holder={o.responsible_name} idle={o.state === 'complete' || o.state === 'cancelled'} mine={release || report}>
        {mayRelease && !d.blockers.length ? <Action label="Release production" variant="primary" operation="lot.release" base={base} confirm={`Release ${fmtNumber(o.quantity)} ${o.unit} for production with this model, drawing and quantity.`} /> : null}
        {live && can.member ? <Action label="Record a report from the maker" variant={o.state === 'producing' ? 'primary' : 'secondary'} operation="lot.report" base={base} description="A report is the maker’s own count. It is not acceptance." fields={[
          text('quantity', `Quantity the maker reported (${o.unit})`, '', { type: 'number', required: true }), { name: 'basis', label: 'That figure is', type: 'select', required: true, options: [{ value: 'cumulative', label: 'The total so far' }, { value: 'increase', label: 'Only what is new' }] }, text('reported_on', 'Date of the report', todayInCompanyTz(), { type: 'date', required: true }),
          text('operation', 'Step reached', '', { help: 'For example welded, coated or packed.' }), text('expected_on', 'Date the maker now expects', '', { type: 'date' }), upload(d.project.id, 'document_id', 'Photo or message', 'FILE.A41'), note('Note', false),
          ...(can.manager ? [{ name: 'correction', label: 'This corrects an earlier total that was too high', type: 'checkbox' as const }] : []),
        ]} /> : null}
      </RecordStep>
      <Split side={<>
        <Section title="Details">
          <Facts items={[
            ['Project', <ProjectLink key="p" project={d.project} />], ['Maker', `${o.maker} (${WORKSHOPS[o.workshop]})`], ['Model', o.submittal ? <Link key="s" className={LINK} href={`/engineering/submittals/${o.submittal.id}`}>{o.submittal.ref} {o.submittal.model}</Link> : null], ['Drawing', o.drawing ? <DocRef key="d" doc={o.drawing} /> : null],
            ['Order', o.order_reference], ['Sample', o.sample_ref], ['Promised', o.promised_on ? fmtDate(o.promised_on) : null], ['Expected', o.forecast_on ? fmtDate(o.forecast_on) : null], ['Released', o.released_at ? `${o.released_by_name}, ${fmtDateTime(o.released_at)}` : null],
          ]} />
        </Section>
        <Section title="History" count={d.history.length}><History events={d.history} /></Section>
      </>}>
        {d.blockers.length ? <Section title="What stops the release"><Blockers items={d.blockers} /></Section> : null}
        <Section title="Other actions"><div className="flex flex-wrap gap-2 px-4 py-3">
          {live && can.member && factory.length ? <RequestInspection checks={factory} base={base} unit={o.unit} label="Factory check" /> : null}
          {live && can.member && site.length ? <RequestInspection checks={site} base={base} unit={o.unit} label="Receiving check" /> : null}
          <ReportDefect projectId={d.project.id} choices={choices} base={{ lot_id: o.id, package_id: o.package_id }} size="sm" />
          {o.state === 'planned' && can.member ? <Action label="Edit" size="sm" operation="lot.save" base={base} fields={lotFields(choices, o)} /> : null}
        </div></Section>
        <Section title="Quantities">
          <div className="space-y-3.5 px-4 py-4 sm:px-5">
            <p className="num text-lg font-semibold"><span className="text-sm font-normal text-muted">Ordered </span>{fmtNumber(o.quantity)} {o.unit}</p>
            {([
              [d.reported, <p key="r" className="num text-sm"><span className="font-semibold">Reported by the maker: </span>{fmtNumber(d.reported)} {o.unit}</p>],
              [d.factory.accepted, <QuantityLine key="f" label="Factory" q={d.factory} unit={o.unit} />], [d.site.accepted, <QuantityLine key="s" label="On site" q={d.site} unit={o.unit} />],
              [d.installed, <p key="i" className="num text-sm"><span className="font-semibold">Fitted: </span>{fmtNumber(d.installed)} {o.unit}</p>],
            ] as Array<[number, React.ReactNode]>).map(([n, line], i) => <div key={i}>{line}<Meter className="mt-1.5" value={Number(o.quantity) ? (Number(n) / Number(o.quantity)) * 100 : 0} done={Number(n) >= Number(o.quantity)} /></div>)}
          </div>
          {live && !d.checks.length ? <p className="border-t border-rule px-4 py-3 text-sm text-muted">This package has no confirmed factory or receiving check, so no unit of the lot can be accepted. Propose one in the quality plan.</p> : null}
        </Section>
        {d.impacts.length ? <Section title="Effects of changes"><Impacts items={d.impacts} can={can} /></Section> : null}
        <Section title="Inspections" count={d.inspections.length}>{d.inspections.length ? d.inspections.map((i) => <InspectionRow key={i.id} x={i} />) : <Empty>No inspection has been requested.</Empty>}</Section>
        {d.defects.length ? <Section title="Defects" count={d.defects.length}>{d.defects.map((x) => <DefectRow key={x.id} x={x} />)}</Section> : null}
        <Section title="Reports from the maker" count={d.reports.length}>
          {d.reports.length ? d.reports.map((r) => (
            <Expandable key={r.id} summary={<span className="block text-sm">
              <span className="flex flex-wrap items-center gap-2"><span className="num font-semibold">{fmtDate(r.reported_on)}</span>{r.in_question ? <Badge tone="danger">Does not add up</Badge> : null}{r.operation ? <span>{r.operation}</span> : null}</span>
              <span className="num block">Maker wrote {fmtNumber(r.quantity)} {r.basis === 'cumulative' ? 'in total' : 'new'}{r.cumulative !== null ? ` · total ${fmtNumber(r.cumulative)}` : ''}{r.increase !== null ? ` · increase ${fmtNumber(r.increase)}` : ''}{r.expected_on ? ` · expected ${fmtDate(r.expected_on)}` : ''}</span>
            </span>}><div className="text-sm">
              {r.note ? <p>{r.note}</p> : null}{r.document ? <p><DocRef doc={r.document} files /></p> : null}<p className="text-muted">{r.by}</p>
            </div></Expandable>
          )) : <Empty>No report yet.</Empty>}
        </Section>
      </Split>
    </>
  );
}
