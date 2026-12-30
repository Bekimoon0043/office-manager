import type { Option } from '@/components/action';
import { fmtDate, fmtDateTime, toLocalInput } from '@/lib/format';
import type { Customer, Figures, IncidentBrief, Product, ProductRelease, ReleaseBrief, Report } from '@/lib/growth/types';
import { Buttons, Do, lines, many, rows } from '@/components/growth/shared';
import { check, moment, person } from '@/components/contracts/shared';
import { note, pick, text } from '@/components/engineering/shared';
import { day } from '@/components/stock/shared';
import { Row, RowLink, StateBadge, Badge } from '@/components/ui/display';

const PLURAL = (n: number, one: string, more: string) => `${n} ${n === 1 ? one : more}`;
export const figureText = (f: Figures) => (f.attempted ? `${f.succeeded} of ${f.planned} installed${f.failed ? `, ${f.failed} failed` : ''}` : `${PLURAL(f.planned, 'installation', 'installations')} planned`);

export function ReleaseRow({ r }: { r: ReleaseBrief }) {
  return <RowLink href={`/products/releases/${r.id}`} refText={r.ref} title={`${r.product ? `${r.product} ` : ''}${r.version}`} emphasis={['reassess', 'paused'].includes(r.state) || r.figures.blocking > 0} meta={<><span className="num">{figureText(r.figures)}</span><span className="num">From {fmtDate(r.window_from)}</span>{r.figures.blocking ? <span className="font-semibold text-danger">Saved work does not open</span> : null}</>} right={<StateBadge kind="sw_release" state={r.state} />} />;
}
export function IncidentRow({ i }: { i: IncidentBrief }) {
  return <RowLink href={`/products/incidents/${i.id}`} refText={i.ref} title={i.title} emphasis={i.major && i.state !== 'closed'} meta={<><span>{i.product ? `${i.product} ` : 'Version '}{i.version}</span>{i.owner ? <span>With {i.owner}</span> : null}<span className="num">Since {fmtDate(i.started_at)}</span></>} right={<>{i.major ? <Badge tone="danger">Major</Badge> : null}<StateBadge kind="cu_incident" state={i.state} /></>} />;
}

export function ProductButton({ p }: { p?: Product }) {
  return <Do op="software.product" base={p ? { product_id: p.id } : undefined} label={p ? 'Change' : 'Add a product'} title={p ? `Change ${p.name}` : 'Add a product'} variant={p ? undefined : 'primary'} redirectTo={p ? undefined : '/products/{product_id}'} description={p ? 'Earlier names are kept.' : undefined} fields={[
    text('name', 'Name', p?.name, { required: true }), { ...note('What it is for', true, 'purpose'), defaultValue: p?.purpose ?? '' }, person('lead_id', 'Product lead', p?.lead_id), person('support_id', 'Support lead', p?.support_id), person('alternate_id', 'Alternate', p?.alternate_id, { required: false }),
    text('data_classes', 'Data it handles', p?.data_classes, { required: true, help: 'For example: drawings of the user, no personal data.' }), text('environments', 'Where it runs', p?.environments, { required: true }), lines('components', 'Parts of the product', { defaultValue: p?.components.join('\n') ?? '' }),
  ]} />;
}
export function CustomerButton({ documents, people, c }: { documents: Option[]; people: Option[]; c?: Customer }) {
  return <Do op="customer.save" base={c ? { customer_id: c.id } : undefined} label={c ? 'Change' : 'Add a customer'} title={c ? `Change ${c.name}` : 'Add a customer'} variant={c ? undefined : 'primary'} redirectTo={c ? undefined : '/products/customers/{customer_id}'} description="Only the people named here see this customer. Keep passwords and access keys out of this register." fields={[
    text('name', 'Organization', c?.name, { required: true }), text('agreement_ref', 'Reference of the agreement', c?.agreement_ref, { required: true }), pick('document_id', 'Agreement', documents, { defaultValue: c?.document_id ?? '' }), rows('contacts', 'Contacts', [{ name: 'name', label: 'Name' }, { name: 'role', label: 'Role' }, { name: 'route', label: 'How to reach them' }], { required: true, defaultRows: c?.contacts.length ? c.contacts : [{}] }),
    person('owner_id', 'Who answers for the customer', c?.owner_id), many('assigned', 'Other people who work with them', people, { defaultValue: c?.assigned ?? [] }), day('starts_on', 'Agreement from', c?.starts_on, { required: true }), day('ends_on', 'Until', c?.ends_on),
  ]} />;
}
type Pickers = Pick<Product, 'operators' | 'reviewers' | 'target_customers'>;
export function ReleaseButton({ builds, lists, r }: { builds: Option[]; lists: Pickers; r?: ProductRelease }) {
  return <Do op="software.release" kit="release" base={r ? { release_id: r.id, build_id: r.build_id } : undefined} label={r ? 'Change' : 'Prepare a release'} title={r ? 'Change the release' : 'Prepare a release'} variant={r ? undefined : 'primary'} redirectTo={r ? undefined : '/products/releases/{release_id}'} description={r ? 'The build must be checked again after a change.' : 'Start with a small group. The next group opens only after the first one is installed.'} fields={[
    ...(r ? [] : [pick('build_id', 'Build', builds, { required: true })]), { ...note('Who it is for', true, 'audience'), defaultValue: r?.audience ?? '' }, { ...note('What changes for them', true, 'changes'), defaultValue: r?.changes ?? '' }, { ...note('Data for the test', true, 'test_data'), defaultValue: r?.test_data ?? '' },
    rows('targets', 'Installations', [{ name: 'name', label: 'Name of the installation' }, { name: 'group_no', label: 'Group', type: 'number' }, { name: 'customer_id', label: 'Customer', options: lists.target_customers, optional: true }], { required: true, defaultRows: r?.targets.map((t) => ({ name: t.name, group_no: String(t.group_no), customer_id: t.customer_id ?? '' })) ?? [{ group_no: '1' }] }),
    moment('window_from', 'Install from', { defaultValue: toLocalInput(r?.window_from) }), moment('window_to', 'Install until', { defaultValue: toLocalInput(r?.window_to) }), moment('observe_until', 'Watch it until', { defaultValue: toLocalInput(r?.observe_until) }), pick('operator_id', 'Who installs it', lists.operators, { required: true, defaultValue: r?.operator_id ?? '' }), pick('reviewer_id', 'Independent reviewer', lists.reviewers, { required: true, defaultValue: r?.reviewer_id ?? '' }),
  ]} />;
}

/** One customer's case in an incident, with every answer that was given. */
export function ReportItem({ r, title, can = true }: { r: Report; title: React.ReactNode; can?: boolean }) {
  const late = r.state === 'open' && new Date(r.next_response_at).getTime() < Date.now();
  return (
    <Row emphasis={late}>
      <div className="flex flex-wrap justify-between gap-2"><p className="font-semibold">{title}</p><StateBadge kind="cu_incident" state={r.state} /></div>
      <p>{r.summary}</p><p className="text-muted">{r.reporter}, {r.channel}. With {r.owner_name}</p>
      {r.messages.map((m) => <p key={m.id} className="mt-1 border-l-2 border-rule pl-3">{m.body} <span className="num text-muted">{m.by_name}, {fmtDateTime(m.at)}</span></p>)}
      {r.recovered_note ? <p className="mt-1 text-ok">{r.recovered_note}</p> : null}
      {r.state === 'open' ? <><p className={late ? 'num font-semibold text-danger' : 'num text-muted'}>Next answer by {fmtDateTime(r.next_response_at)}</p>{can ? <Buttons><Do op="customer.report" kit="answer" size="sm" variant={late ? 'primary' : undefined} base={{ report_id: r.id }} label="Record an answer" title="Record an answer" description="Record what you told this customer. Name no other customer." fields={[note('Answer', true, 'body'), moment('next_response_at', 'Next answer by', { required: false }), check('recovered', 'The customer confirmed that it works again')]} /></Buttons> : null}</> : null}
    </Row>
  );
}
