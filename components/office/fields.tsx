import { SUPPORT_TYPES, PAPER_KINDS, PARTS, type Home, type OfficeCase } from '@/lib/office';
import { choose } from '@/lib/stock';
import { projectOptions } from '@/lib/data';
import { createClient } from '@/lib/supabase/server';
import { toLocalInput } from '@/lib/format';
import { check, moment, person } from '@/components/contracts/shared';
import { note, pick, text } from '@/components/engineering/shared';
import { choices, day, number } from '@/components/stock/shared';
import type { FieldSpec, Option } from '@/components/action';

/** One upload, filed with the office records. Personal papers go to the staff records, which only management and the person can open. */
export const file = (label: string, o: { cls?: string; required?: boolean; help?: string; name?: string; target?: string } = {}): FieldSpec => ({
  name: o.name ?? 'document_file', label, type: 'files', required: o.required, help: o.help, register: { target: o.target ?? 'document_id', fixedClass: o.cls ?? 'FILE.C08', single: true },
});
export const personal = (label: string, o: { required?: boolean; help?: string; target?: string } = {}) => file(label, { cls: 'FILE.C03', help: 'Only you and the people who handle this case can open it.', ...o });
export async function people(): Promise<Option[]> {
  const { data } = await (await createClient()).from('people').select('id, full_name').eq('status', 'active').eq('is_service_account', false).order('full_name');
  return (data ?? []).map((p) => ({ value: p.id as string, label: p.full_name as string }));
}
const str = (v: unknown) => (v === null || v === undefined ? '' : String(v));

export function leaveFields(types: Option[], c?: OfficeCase): FieldSpec[] {
  const l = c?.leave;
  return [
    pick('type_id', 'Kind of absence', types, { required: true, defaultValue: l?.type_id ?? '' }),
    pick('part', 'How long', choose(PARTS), { required: true, defaultValue: l?.part ?? 'full' }),
    day('starts_on', 'First day', l?.starts_on, { required: true }), day('ends_on', 'Last day', l?.ends_on, { help: 'Leave it empty for a single day.' }),
    text('from_time', 'From (for example 09:00)', l?.from_time?.slice(0, 5), { showIf: { field: 'part', equals: 'hours' } }), text('to_time', 'Until (for example 11:30)', l?.to_time?.slice(0, 5), { showIf: { field: 'part', equals: 'hours' } }),
    note('Reason', false, 'reason', 'Only your supervisor and management can read this.'),
    text('place', 'Where you can be reached', l?.place),
    person('substitute_id', 'Colleague who could stand in', l?.substitute_id, { required: false, help: 'A suggestion. It gives your colleague no right to decide.' }),
    personal('Supporting paper'),
  ];
}
export const supplyFields = async (): Promise<FieldSpec[]> => [
  pick('item_id', 'Known item', await choices('items'), { help: 'Leave it empty when it is not in the list, and describe it below.' }),
  text('description', 'What you need'), text('unit', 'Counted in', 'piece', { help: 'For example piece, box or pack.' }), number('quantity', 'Quantity', 1), text('purpose', 'What it is for', '', { required: true }), day('needed_on', 'Needed on', '', { required: true }),
];
export const supportFields: FieldSpec[] = [
  text('subject', 'What is wrong', '', { required: true }), pick('type', 'Kind', choose(SUPPORT_TYPES), { required: true }), note('What you see and since when', true, 'text', 'Never write a password here.'), check('stops_work', 'I cannot work because of this'), file('Photo or screenshot'),
];
export const errandFields = async (): Promise<FieldSpec[]> => [
  text('office', 'Which office', '', { required: true }), text('subject', 'What must be done there', '', { required: true }), text('result', 'What must come back', '', { required: true, help: 'For example a stamped copy.' }), day('due_on', 'Needed by', '', { required: true }),
  text('bring', 'What to take along'), number('limit', 'Cost limit (ETB)', undefined, { required: false }), pick('project_id', 'Project', await projectOptions()), file('Paper for the office'),
];
export async function travelFields(c?: OfficeCase): Promise<FieldSpec[]> {
  const d = c?.details ?? {};
  return [
    text('destination', 'Where to', str(d.destination), { required: true }), text('purpose', 'Why', str(d.purpose), { required: true }), text('result', 'What the trip must bring', str(d.result), { required: true }), day('starts_on', 'First day', str(d.starts_on), { required: true }), day('ends_on', 'Last day', str(d.ends_on), { required: true }),
    text('itinerary', 'Route, transport and nights', str(d.itinerary), { type: 'textarea', required: true }), number('cost', 'Expected cost', d.cost === undefined ? 0 : Number(d.cost), { help: 'Enter 0 when the trip costs nothing.' }), text('currency', 'Currency', str(d.currency) || 'ETB'), text('cost_basis', 'How you know the cost', str(d.cost_basis), { help: 'Needed when the trip costs something.' }),
    check('advance', 'I need an advance', { defaultValue: d.advance === true }), pick('project_id', 'Project', await projectOptions(), { defaultValue: c?.project?.id ?? '' }),
  ];
}
export async function letterFields(c?: OfficeCase, answers?: OfficeCase): Promise<FieldSpec[]> {
  const d = c?.details ?? {};
  return [
    text('recipient', 'To', str(d.recipient) || str(answers?.details?.sender), { required: true }), text('address', 'Address or email', str(d.address)), text('subject', 'Subject', c?.title ?? (answers ? `Answer: ${answers.title}` : ''), { required: true }), check('signature', 'It needs the signature of the company', { defaultValue: d.signature !== false }),
    moment('due_at', 'Must be sent by', { required: false, defaultValue: toLocalInput(c?.due_at ?? answers?.due_at ?? null) }), ...(answers || c ? [] : [pick('project_id', 'Project', await projectOptions())]), file('The letter', { required: true, help: 'This exact version is released. A later change needs a new release.' }),
  ];
}
export async function meetingFields(c?: OfficeCase): Promise<FieldSpec[]> {
  const d = c?.details ?? {};
  return [
    text('title', 'Subject', c?.title, { required: true }), moment('at', 'Start', { defaultValue: toLocalInput(str(d.at) || null) }), moment('until', 'End', { defaultValue: toLocalInput(str(d.until) || null) }), text('place', 'Place or link', str(d.place)), person('chair_id', 'Who leads the meeting', str(d.chair_id), { help: 'This person confirms the minutes.' }),
    { name: 'people', label: 'Invited', type: 'multiselect', options: await people(), defaultValue: c?.attendees?.map((a) => a.id) ?? [] }, text('guests', 'Guests from outside', str(d.guests)), text('agenda', 'Agenda', str(d.agenda), { type: 'textarea', required: true }), pick('project_id', 'Project', await projectOptions(), { defaultValue: c?.project?.id ?? '', help: 'Everybody invited must be able to open the project.' }),
  ];
}
export async function noticeFields(me: string, c?: OfficeCase, replaces: Option[] = []): Promise<FieldSpec[]> {
  const d = c?.details ?? {};
  return [
    pick('type', 'Kind', [{ value: 'memo', label: 'Notice' }, { value: 'policy', label: 'Company rule (management approves)' }], { required: true, defaultValue: str(d.type) || 'memo' }), text('title', 'Title', c?.title, { required: true }), text('summary', 'What everybody must know', str(d.summary), { type: 'textarea', required: true }),
    pick('audience', 'For', [{ value: 'all', label: 'Everybody' }, { value: 'division', label: 'One division' }, { value: 'people', label: 'Named people' }], { required: true, defaultValue: str(d.audience) || 'all' }), { name: 'division_id', label: 'Division', type: 'division', showIf: { field: 'audience', equals: 'division' }, defaultValue: c?.division_id ?? '' },
    { name: 'people', label: 'People', type: 'multiselect', options: await people(), showIf: { field: 'audience', equals: 'people' }, defaultValue: Array.isArray(d.people) ? (d.people as string[]) : [] }, person('issuer_id', 'Who issues it', str(d.issuer_id) || me, { help: 'A lead or a manager. A notice to everybody comes from management.' }),
    day('effective_on', 'Valid from', str(d.effective_on)), day('confirm_by', 'Confirm by', str(d.confirm_by)), ...(replaces.length ? [pick('replaces_id', 'Replaces', replaces, { help: 'Earlier confirmations stay on the earlier version.', defaultValue: str(d.replaces_id) }), check('ask_again', 'Ask everybody to confirm again', { defaultValue: d.ask_again !== false })] : []),
    file('The approved text', { required: true, cls: 'FILE.C07' }),
  ];
}
export const receiveFields = async (): Promise<FieldSpec[]> => [
  text('sender', 'From', '', { required: true }), text('their_ref', 'Their reference'), text('subject', 'Subject', '', { required: true }), moment('received_at', 'Received'), pick('channel', 'How it came', ['Post', 'By hand', 'Email', 'Courier', 'Message'].map((x) => ({ value: x, label: x })), { required: true }), file('The letter', { required: true }),
  person('owner_id', 'Who should answer', '', { required: false, help: 'Without a name it goes to the person responsible for letters.' }), moment('answer_by', 'Suggested answer date', { required: false }), pick('project_id', 'Project', await projectOptions()), check('not_same', 'The same reference was used before, and this is another letter'),
];
export const hiringFields = (c?: OfficeCase): FieldSpec[] => {
  const d = c?.details ?? {};
  return [
    text('role', 'Position', str(d.role), { required: true }), { name: 'division_id', label: 'Division', type: 'division', required: true, defaultValue: c?.division_id ?? '' }, note('Why it is needed', true, 'reason'), text('location', 'Place of work', str(d.location), { required: true }), person('supervisor_id', 'Supervisor', str(d.supervisor_id)), day('starts_on', 'Needed from', str(d.starts_on), { required: true }),
    text('resources', 'Equipment and access needed', str(d.resources), { type: 'textarea', required: true }), text('terms', 'Pay range and terms', str(c?.private?.terms), { type: 'textarea', help: 'Only you and management can read this. Interviewers cannot.' }),
  ];
};
export const moveFields = (c?: OfficeCase): FieldSpec[] => [
  { name: 'division_id', label: 'New division', type: 'division', required: true, defaultValue: c?.division_id ?? '' }, person('supervisor_id', 'New supervisor', str(c?.details?.supervisor_id)), day('starts_on', 'First day there', str(c?.details?.starts_on), { required: true }), text('job_title', 'New job title', str(c?.details?.job_title), { help: 'Leave it empty when it stays the same.' }), note('Reason', true, 'reason'),
];
export const departureFields: FieldSpec[] = [
  moment('effective_at', 'When the access ends', { help: 'At this moment the login stops, whatever is still open.' }), note('Reason', true, 'reason', 'Only you and management can read this.'), person('owner_id', 'Who runs the clearance', '', { required: false }),
];
export const startFields = (o: { supervisor?: string | null; location?: string | null } = {}): FieldSpec[] => [
  person('supervisor_id', 'Supervisor', o.supervisor), day('starts_on', 'First day', '', { required: true }), text('location', 'Place of work', o.location), text('terms', 'Agreed terms', '', { type: 'textarea', required: true, help: 'Only management can read this.' }), day('review_on', 'Date of the first review', '', { help: 'Only as the signed terms state it. Leave it empty when you do not have the date.' }), personal('Signed terms', { target: 'terms_document_id', help: 'Needed with a review date.' }),
  text('equipment', 'Equipment to prepare'), text('access', 'Programs and access to prepare'),
];
export const paperFields = (o: { kind?: string; title?: string; required: boolean; date?: boolean }): FieldSpec[] => [
  pick('kind', 'Kind', choose(PAPER_KINDS), { required: true, defaultValue: o.kind ?? '' }), text('title', 'Name of the paper', o.title, { required: true }), ...(o.date ? [day('due_on', 'Needed by', '', { help: 'Used when you ask for the paper without a file.' })] : []), day('expires_on', 'Valid until'), personal('The paper', { required: o.required, help: 'Only the employee and management can open it.' }), note('Note', false),
];
export const newLeaveNeeds = (h: Home) => (h.types.length ? null : 'Management has not confirmed a leave rule yet. You can report an urgent absence.');
