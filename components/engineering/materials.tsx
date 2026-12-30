import { fmtDate, fmtNumber } from '@/lib/format';
import type { ProjectChoices } from '@/lib/data';
import { LIFE_UNITS, opts, RESULTS, WORKSHOPS, type Can, type EngineeringFile, type Life, type LotDetail, type SubmittalDetail } from '@/lib/engineering';
import { Action, type FieldSpec, type Option } from '@/components/action';
import { Badge, Empty, RowLink, Section, StateBadge } from '@/components/ui/display';
import { DocRef, packageField, packageOptions, pick, text, upload } from './shared';

export function submittalFields(projectId: string, packages: Option[], requirements: Option[], v?: SubmittalDetail['submittal']): FieldSpec[] {
  return [
    text('title', 'Item', v?.title, { required: true, help: 'For example circulation pump.' }), text('specification', 'What is specified', v?.specification, { type: 'textarea', required: true }),
    text('manufacturer', 'Manufacturer', v?.manufacturer, { required: true }), text('model', 'Exact model', v?.model, { required: true }),
    packageField(packages, v?.package_id), pick('requirement_id', 'Requirement', requirements, { defaultValue: v?.requirement_id ?? '' }),
    text('quantity', 'Quantity', v?.quantity, { type: 'number' }), text('unit', 'Unit', v?.unit),
    upload(projectId, 'data_document_id', 'Manufacturer’s data sheet', 'FILE.A24', { help: v?.data ? `Leave empty to keep ${v.data.ref}.` : undefined }),
    {
      name: 'compliance', label: 'Comparison with each requirement', type: 'rows', help: 'One line per requirement. A name or a size alone shows nothing.',
      columns: [{ name: 'requirement', label: 'Required' }, { name: 'offered', label: 'Offered' }, { name: 'result', label: 'Result', options: opts(RESULTS) }, { name: 'exception', label: 'Exception, if it does not comply', optional: true }],
      defaultRows: v?.compliance.map((c) => ({ requirement: c.requirement, offered: c.offered, result: c.result, exception: c.exception ?? '' })),
    },
    text('sample_ref', 'Sample reference', v?.sample_ref), text('sample_holder', 'Where the sample is kept', v?.sample_holder), text('sample_result', 'Sample result', v?.sample_result),
  ];
}

export function lotFields(choices: ProjectChoices, v?: LotDetail['lot']): FieldSpec[] {
  return [
    packageField(choices.packages, v?.package_id, true), text('name', 'What is produced', v?.name, { required: true }), text('maker', 'Maker', v?.maker, { required: true }),
    pick('workshop', 'Where', opts(WORKSHOPS), { required: true, defaultValue: v?.workshop ?? '' }), text('quantity', 'Quantity', v?.quantity, { type: 'number', required: true }), text('unit', 'Unit', v?.unit, { required: true }),
    { name: 'responsible_id', label: 'Responsible engineer', type: 'person', required: true, defaultValue: v?.responsible_id ?? '' },
    pick('submittal_id', 'Model', choices.submittals, { defaultValue: v?.submittal_id ?? '' }), pick('drawing_document_id', 'Fabrication drawing', choices.documents, { defaultValue: v?.drawing_document_id ?? '' }),
    text('order_reference', 'Order reference', v?.order_reference), text('sample_ref', 'Approved sample', v?.sample_ref), text('promised_on', 'Promised date', v?.promised_on, { type: 'date' }), text('forecast_on', 'Expected date', v?.forecast_on, { type: 'date' }),
  ];
}

const lifeFields = (projectId: string, can: Can, l?: Life): FieldSpec[] => [
  text('rating_text', 'Life exactly as the maker states it', l?.rating_text, { required: true, help: 'For example “L70 at 50,000 h, 25 °C”.' }),
  text('life_low', 'Lower value', l?.life_low, { type: 'number' }), text('life_high', 'Upper value', l?.life_high, { type: 'number' }), pick('life_unit', 'Unit', opts(LIFE_UNITS), { required: true, defaultValue: l?.life_unit ?? 'hours' }),
  pick('coverage', 'The figure is about', [{ value: 'component', label: 'One component' }, { value: 'system', label: 'The whole system' }], { required: true, defaultValue: l?.coverage ?? 'component' }),
  text('conditions', 'Conditions of the figure', l?.conditions, { type: 'textarea' }), upload(projectId, 'source_document_id', 'Data sheet', 'FILE.A24', { help: l?.source ? `Leave empty to keep ${l.source.ref}.` : undefined }), text('source_page', 'Page', l?.source_page),
  { name: 'responsible_id', label: 'Responsible engineer', type: 'person', required: true, defaultValue: l?.responsible_id ?? can.me }, text('serial', 'Serial number', l?.serial),
  text('commissioned_on', 'Commissioned on', l?.commissioned_on, { type: 'date' }), text('meter_id', 'Meter', l?.meter_id), text('initial_reading', 'Reading at the start', l?.initial_reading, { type: 'number' }), text('next_review_on', 'Review on', l?.next_review_on, { type: 'date' }),
];

export function LifeList({ items, projectId, can, today, submittalId }: { items: Life[]; projectId: string; can: Can; today?: string; submittalId?: string }) {
  return (
    <>
      {items.length ? items.map((l) => (
        <div key={l.id} id={l.id} className="scroll-mt-20 border-b border-rule px-4 py-3 text-sm">
          <div className="flex flex-wrap items-center gap-2"><span className="num text-muted">{l.ref}</span><StateBadge kind="life" state={l.state} />{l.coverage === 'component' ? <Badge>One component only</Badge> : null}</div>
          <p className="mt-1 font-semibold">{l.model}{l.serial ? <span className="num"> · serial {l.serial}</span> : null}</p>
          <p>“{l.rating_text}”{l.conditions ? <span className="text-muted"> · {l.conditions}</span> : null}</p>
          <p className="num">{l.remaining_low !== null ? `${fmtNumber(l.used)} ${l.life_unit} used, at least ${fmtNumber(l.remaining_low)} left on the lower figure` : l.used !== null ? `${fmtNumber(l.used)} ${l.life_unit} used` : 'Remaining use is not known'}</p>
          {l.missing ? <p className="text-muted">Not recorded: {l.missing}</p> : null}
          <p className="text-muted">{l.responsible_name}{l.verified_by_name ? ` · source verified by ${l.verified_by_name}` : ''}{l.next_review_on ? <span className="num"> · review {fmtDate(l.next_review_on)}</span> : null}</p>
          {l.source ? <p><DocRef doc={l.source} />{l.source_page ? `, page ${l.source_page}` : ''}</p> : null}
          {l.readings.length ? (
            <details className="mt-1"><summary className="flex min-h-11 cursor-pointer items-center font-semibold text-brand">Readings ({l.readings.length})</summary>
              <ol className="border-t border-rule">{l.readings.map((r, i) => <li key={i} className="num border-b border-rule py-2 last:border-b-0">{fmtDate(r.read_on)}: {fmtNumber(r.reading)}{r.meter_reset ? ` (new meter ${r.meter_id ?? ''})` : ''} · total {fmtNumber(r.cumulative)} · {r.by}{r.note ? <span className="block text-muted">{r.note}</span> : null}</li>)}</ol>
            </details>
          ) : null}
          <div className="mt-2 flex flex-wrap gap-2 empty:hidden">
            {l.state === 'draft' && can.checker && l.created_by !== can.me && l.source ? <Action label="Verify the source" size="sm" operation="life.verify" base={{ life_id: l.id }} confirm="Confirm that the figure, unit and conditions match the data sheet." /> : null}
            {can.member && l.life_unit !== 'years' && l.commissioned_on ? <Action label="Record a reading" size="sm" operation="life.reading" base={{ life_id: l.id }} fields={[{ name: 'reading', label: 'Meter reading', type: 'number', required: true }, { name: 'read_on', label: 'Read on', type: 'date', required: true, defaultValue: today }, { name: 'meter_reset', label: 'The meter was replaced or reset', type: 'checkbox' }, { name: 'meter_id', label: 'New meter', required: true, showIf: { field: 'meter_reset', equals: true } }, { name: 'note', label: 'Note', type: 'textarea' }]} /> : null}
            {can.member ? <Action label="Edit" size="sm" operation="life.save" base={{ life_id: l.id }} description="The source must be verified again after a change." fields={lifeFields(projectId, can, l)} /> : null}
          </div>
        </div>
      )) : <Empty>No operating life is on record.</Empty>}
      {submittalId && can.member ? <div className="px-4 py-3"><Action label="Record operating life" size="sm" operation="life.save" base={{ submittal_id: submittalId }} description="Copy the maker’s figure. It is never turned into a promise about the whole system." fields={lifeFields(projectId, can)} /></div> : null}
    </>
  );
}

export function MaterialsView({ e, choices }: { e: EngineeringFile; choices: ProjectChoices }) {
  const { can, project: p } = e;
  const subs = e.submittals ?? [], lots = e.lots ?? [];
  return (
    <>
      <Section title="Models and materials" count={subs.length} className="mb-5" action={can.member ? <Action label="New submittal" size="sm" operation="submittal.save" base={{ project_id: p.id }} redirectTo="/engineering/submittals/{submittal_id}" fields={submittalFields(p.id, packageOptions(e.packages), (e.requirements ?? []) as Option[])} /> : null}>
        {subs.length ? subs.map((s) => (
          <RowLink key={s.id} href={`/engineering/submittals/${s.id}`} refText={s.ref} title={`${s.manufacturer} ${s.model}`} meta={<><span>{s.title}</span>{s.replaces ? <span>Substitute for {s.replaces}</span> : null}{s.to_assess ? <span className="font-semibold text-danger">Effects not assessed</span> : null}</>} right={<StateBadge kind="submittal" state={s.state} />} />
        )) : <Empty>No model has been submitted.</Empty>}
      </Section>
      <Section title="Production lots" count={lots.length} className="mb-5" action={can.member ? <Action label="New lot" size="sm" operation="lot.save" redirectTo="/engineering/lots/{lot_id}" fields={lotFields(choices)} /> : null}>
        {lots.length ? lots.map((o) => (
          <RowLink key={o.id} href={`/engineering/lots/${o.id}`} refText={`${o.ref} · ${WORKSHOPS[o.workshop]}`} title={o.name}
            meta={<><span>{o.maker}</span><span className="num">{fmtNumber(o.quantity)} {o.unit}: {fmtNumber(o.reported)} reported, {fmtNumber(o.factory.accepted)} accepted at the factory, {fmtNumber(o.site.accepted)} accepted on site, {fmtNumber(o.installed)} fitted</span></>}
            right={<><StateBadge kind="lot" state={o.state} />{o.forecast_on ?? o.promised_on ? <span className="num text-muted">{fmtDate(o.forecast_on ?? o.promised_on)}</span> : null}</>} />
        )) : <Empty>No production lot is on record.</Empty>}
      </Section>
      <Section title="Operating life" count={e.life?.length ?? 0}><LifeList items={e.life ?? []} projectId={p.id} can={can} today={e.today} /></Section>
    </>
  );
}
