import { ADJUSTMENTS, DOMAINS, NOTICE_KINDS, PARTIES, PROOFS, TAXES, TERM_KINDS, UNITS, WEEKDAYS, type ContractDetail, type Term } from '@/lib/contracts';
import { choose } from '@/lib/stock';
import type { FieldSpec, Option } from '@/components/action';
import { amount, YES, paper } from '@/components/buying/shared';
import { pick, text } from '@/components/engineering/shared';
import { day, number } from '@/components/stock/shared';
import { check, person, recipientRows } from '@/components/contracts/shared';

const s = (v: unknown) => (v === null || v === undefined ? '' : String(v));

export function contractFields(o: { project?: string; packages: Option[]; d?: ContractDetail }): FieldSpec[] {
  const c = o.d?.contract;
  return [
    text('title', 'Name', c?.title, { required: true }), text('counterparty', 'The other party', c?.counterparty, { required: true }), text('number', 'Contract number', c?.number, { required: true }), day('signed_on', 'Signed on', c?.signed_on, { required: true }), day('effective_on', 'In force from', c?.effective_on, { required: true }), day('completion_on', 'Completion date in the contract', c?.completion_on),
    text('currency', 'Currency', c?.currency ?? 'ETB', { required: true }), pick('tax_basis', 'Tax', choose(TAXES), { required: true, defaultValue: c?.tax_basis ?? '' }), number('original_value', 'Signed amount', c?.original_value ?? null),
    { name: 'lines', label: 'Lines of the signed price list', type: 'rows', help: 'Together they must give the signed amount.', defaultRows: o.d?.lines.length ? o.d.lines.map((l) => ({ code: l.code, description: l.description, location: s(l.location), package_id: s(l.package_id), unit: l.unit, quantity: s(l.signed), rate: s(l.rate), amount: s(l.signed_amount), ...(l.provisional ? { provisional: 'true' } : {}) })) : [{}],
      columns: [{ name: 'code', label: 'Code' }, { name: 'description', label: 'Description' }, { name: 'location', label: 'Place', optional: true }, ...(o.packages.length ? [{ name: 'package_id', label: 'Work package', options: o.packages, optional: true }] : []), { name: 'unit', label: 'Unit' }, { name: 'quantity', label: 'Quantity' }, { name: 'rate', label: 'Rate', optional: true }, { name: 'amount', label: 'Amount, if the line has no rate', optional: true }, { name: 'provisional', label: 'Provisional amount', options: YES, optional: true }] },
    text('lines_note', 'Why the lines do not add up', c?.lines_note, { help: 'Only if the signed list itself does not add up.' }), text('precedence', 'Which paper comes first if they differ', c?.precedence, { type: 'textarea' }), text('unclear', 'What is unclear in the contract', c?.unclear, { type: 'textarea' }),
    paper('Signed contract', { project: o.project ?? c?.project_id, cls: 'FILE.A03', help: 'For the client contract you can leave it empty. The agreement already checked on the project is used.' }),
  ];
}

export const termFields = (me: string, t?: Term): FieldSpec[] => [
  text('title', 'Name', t?.title, { required: true }), pick('kind', 'Kind', choose(TERM_KINDS), { required: true, defaultValue: t?.kind ?? '' }), pick('party', 'Who must do it', choose(PARTIES), { required: true, defaultValue: t?.party ?? 'us' }), text('clause', 'Clause', t?.clause, { required: true }), text('page', 'Page', t?.page), text('language', 'Language of the text', t?.language),
  text('source_text', 'Exact text of the contract', t?.source_text, { type: 'textarea', required: true }), text('meaning', 'What it means for us', t?.meaning, { type: 'textarea', required: true }), pick('domain', 'Who confirms this reading', choose(DOMAINS), { required: true, defaultValue: t?.domain ?? '' }), person('owner_id', 'Who follows it', t?.owner_id ?? me), person('backup_id', 'Backup', t?.backup_id, { required: false }),
  text('trigger_event', 'The time starts when', t?.trigger_event, { required: true }), text('interval_value', 'Time allowed', t?.interval_value, { type: 'number', help: 'Leave it empty if the contract sets no time.' }), pick('interval_unit', 'Counted in', choose(UNITS), { defaultValue: t?.interval_unit ?? '' }), check('include_first', 'The starting day counts as the first day', { defaultValue: t?.include_first ?? false }),
  text('cutoff', 'Closes at, for example 17:00', t?.cutoff?.slice(0, 5), { help: 'Needed for days, weeks and months. Take it from the contract, not from our office hours.' }), text('time_zone', 'Time zone', t?.time_zone ?? 'Africa/Addis_Ababa'), pick('adjustment', 'If the last day is not a working day', choose(ADJUSTMENTS), { defaultValue: t?.adjustment ?? 'none' }),
  text('calendar_name', 'Calendar of the contract', t?.calendar_name, { help: 'Needed for working days.' }), { name: 'rest_days', label: 'Rest days', type: 'multiselect', options: choose(WEEKDAYS), defaultValue: (t?.rest_days ?? []).map(String) }, { name: 'holidays', label: 'Holidays, one date on each line', type: 'lines', placeholder: '2027-05-05', defaultValue: (t?.holidays ?? []).join('\n') },
  text('lead_days', 'Remind this many days earlier', t?.lead_days ?? 1, { type: 'number' }), text('required_content', 'What the paper must contain', t?.required_content, { type: 'textarea' }), text('channel', 'How it must be sent', t?.channel), text('address', 'Where it must be sent', t?.address), text('copies', 'Copies to', t?.copies), pick('proof', 'Proof needed', choose(PROOFS), { defaultValue: t?.proof ?? 'delivery' }),
];

export const noticeFields = (o: { project: string; clocks?: Option[]; events?: Option[]; n?: { kind: string; title: string; facts: string; unknown: string | null }; recipients?: Array<Record<string, string>>; kind?: string }): FieldSpec[] => [
  pick('kind', 'Kind', choose(NOTICE_KINDS), { required: true, defaultValue: o.n?.kind ?? o.kind ?? 'first' }), text('title', 'Subject', o.n?.title, { required: true }), ...(o.clocks?.length ? [pick('clock_id', 'Deadline it meets', o.clocks)] : []), ...(o.events?.length ? [pick('event_id', 'Instruction or delay it is about', o.events)] : []),
  text('facts', 'What happened', o.n?.facts, { type: 'textarea', required: true, help: 'Only facts. The price is not needed for a first notice.' }), text('unknown', 'What is not known yet', o.n?.unknown, { type: 'textarea' }), recipientRows(o.recipients ?? [{}]), paper('Letter that will be signed', { project: o.project, cls: 'FILE.A06' }),
];

export const shareRows = (certs: Option[], required = false): FieldSpec => ({ name: 'shares', label: 'Certificates it pays', type: 'rows', required, help: 'Leave it empty if you do not know yet.', defaultRows: certs.length === 1 ? [{ cert_id: certs[0].value }] : [{}], columns: [{ name: 'cert_id', label: 'Certificate', options: certs }, { name: 'amount', label: 'Amount' }] });
export const receiptFields = (currency: string, project: string, certs: Option[]): FieldSpec[] => [amount('Amount received', currency), day('received_on', 'Received on', '', { required: true }), text('bank_ref', 'Bank reference', '', { required: true }), text('payer', 'Paid by', '', { required: true }), ...(certs.length ? [shareRows(certs)] : []), paper('Bank record', { project, cls: 'FILE.A11', required: true })];
