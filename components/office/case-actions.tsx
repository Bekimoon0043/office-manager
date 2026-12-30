import type { ReactNode } from 'react';
import { choose } from '@/lib/stock';
import { METHODS } from '@/lib/buying';
import { fmtNumber, toLocalInput } from '@/lib/format';
import type { OfficeCase } from '@/lib/office';
import { Action, type FieldSpec } from '@/components/action';
import { check, moment, person } from '@/components/contracts/shared';
import { note, pick, text } from '@/components/engineering/shared';
import { choices, day, number } from '@/components/stock/shared';
import { departureFields, file, hiringFields, leaveFields, letterFields, meetingFields, moveFields, noticeFields, people, personal, travelFields } from '@/components/office/fields';

const resultField = (label: string, help: string) => file(label, { required: true, help });

/** What this reader may do now with this case. The first item is the step that waits for them. */
export async function caseActions(c: OfficeCase): Promise<{ main: ReactNode[]; more: ReactNode[] }> {
  const main: ReactNode[] = [], more: ReactNode[] = [], can = c.can, d = c.details ?? {}, base = { case_id: c.id };
  if (c.closed_at || c.reach === 'cover') return { main, more };
  const open = c.state === 'open', checkState = c.state === 'check', out = c.state === 'outside', returned = c.state === 'returned';
  const yes = (label: string, operation: string, extra: Record<string, unknown> = {}, confirm?: string) => <Action key={label} label={label} variant="primary" operation={operation} base={{ ...base, accept: true, ...extra }} confirm={confirm ?? `${label}?`} />;
  const back = (label: string, operation: string, field = 'text') => <Action key={label} label={label} operation={operation} base={{ ...base, accept: false }} fields={[note('What is missing', true, field)]} />;
  const add = (label: string, operation: string, fields: FieldSpec[], o: { base?: Record<string, unknown>; description?: string; primary?: boolean; disabledReason?: string | null } = {}) => <Action key={label} label={label} variant={o.primary === false ? 'secondary' : 'primary'} operation={operation} base={{ ...base, ...o.base }} description={o.description} disabledReason={o.disabledReason} fields={fields} />;
  const reason = note('Reason', true, 'reason');

  switch (c.kind) {
    case 'leave': {
      const l = c.leave!;
      if (can.subject && !l.approved_at && (returned || open)) main.push(add(l.urgent ? 'Complete my request' : 'Correct and send again', 'leave.request', leaveFields(c.types ?? [], c)));
      if (l.approved_at && open && (can.subject || can.supervises)) more.push(add('Ask for other dates', 'leave.change', [day('starts_on', 'First day', l.starts_on), day('ends_on', 'Last day', l.ends_on), reason], { primary: false, description: 'The approved dates stay in force until the change is decided.' }));
      if (can.subject || (l.urgent && !l.approved_at && can.supervises)) more.push(<Action key="cancel" label="Withdraw" variant="quiet" operation="leave.cancel" base={base} fields={[reason]} />);
      break;
    }
    case 'hiring':
      if (returned && can.requester) main.push(add('Correct and send again', 'hiring.request', hiringFields(c)));
      if (open && c.reach === 'whole') main.push(add('Register a candidate', 'candidate.save', [text('name', 'Name', '', { required: true }), text('contact', 'Phone or email'), text('source', 'How this person found us'), personal('Application', { help: 'Only you, management and the interviewers of this person can open it.' }), note('Private note', false, 'private_note', 'For example the wished pay. Interviewers cannot read it.')], { primary: !c.candidates?.length }));
      if (c.reach === 'whole') more.push(<Action key="close" label="Close without an appointment" variant="quiet" operation="hiring.close" base={base} fields={[reason]} />);
      break;
    case 'onboarding': {
      const ready = !c.tracks?.some((t) => t.state === 'open');
      if (open && can.supervises && !d.started_on) main.push(add('Confirm the first day', 'onboarding.started', [day('started_on', 'Came on', String(d.starts_on ?? ''), { required: true })], { primary: false }));
      if (open && can.mgt && !can.subject && !d.review_on && !d.no_review) main.push(add('Enter the first review', 'onboarding.review_date', [check('none', 'The terms state no first review'), day('review_on', 'Date in the signed terms', '', { showIf: { field: 'none', equals: false } }), personal('Signed terms', { help: 'The date is taken only from this paper.' }), note('Reason when there is no review', false, 'reason')], { primary: false }));
      if (open && can.leads && !can.subject) main.push(<Action key="close" label="Close the preparation" variant={ready ? 'primary' : 'secondary'} operation="onboarding.close" base={base} confirm="Close the preparation?" disabledReason={ready ? null : 'Some checks are open.'} />);
      if (can.mgt && !d.started_on) more.push(<Action key="stop" label="The appointment does not take place" variant="quiet" operation="onboarding.cancel" base={base} fields={[reason]} />);
      break;
    }
    case 'probation':
      if (open && can.supervises && !can.subject) main.push(add('Send the evidence', 'probation.evidence', [note('Results, with the work they come from', true, 'results'), note('What held the person back', true, 'dependencies', 'Late material, missing decisions or absence are not the person’s fault.'), note('Your advice to management', true, 'advice', 'The employee sees the results and the holds. Your advice goes to management.')]));
      if (checkState && can.subject && !d.answer) main.push(add('Answer', 'probation.answer', [note('Your answer', true, 'answer')]));
      if (checkState && can.mgt && !can.subject) main.push(add('Decide', 'probation.decide', [pick('outcome', 'Decision', choose({ confirmed: 'Confirmed', extended: 'Extended by agreement', ends: 'The employment ends' }), { required: true }), day('review_on', 'New review date', '', { showIf: { field: 'outcome', equals: 'extended' } }), personal('Agreed extension', { help: 'Needed for an extension.' }), ...(d.answer ? [] : [check('no_answer', 'The employee had the chance to answer')]), reason]));
      break;
    case 'transfer':
      if (returned && can.requester) main.push(add('Correct and send again', 'move.request', moveFields(c), { base: { person_id: c.person_id } }));
      if (open && !can.subject && (can.leads || can.supervises)) { if (d.applied_at) main.push(<Action key="close" label="Close the move" variant="primary" operation="move.close" base={base} confirm="Close the move?" disabledReason={c.uncovered ? 'Decide on the open duties first.' : null} />); }
      if (!d.applied_at && !can.subject && (can.leads || can.supervises)) more.push(<Action key="cancel" label="The move does not take place" variant="quiet" operation="move.close" base={{ ...base, cancel: true }} fields={[reason]} />);
      break;
    case 'departure': {
      const ready = !c.tracks?.some((t) => t.state === 'open');
      if (returned && can.requester) main.push(add('Correct and send again', 'departure.open', departureFields, { base: { person_id: c.person_id } }));
      if (open && can.mgt && !can.subject && d.ended_at) main.push(<Action key="close" label="Close the clearance" variant={ready ? 'primary' : 'secondary'} operation="departure.close" base={base} fields={[note('Closing note', true, 'note')]} disabledReason={ready ? null : 'Some checks are open.'} />);
      if (open && can.mgt && !can.subject && !d.ended_at) more.push(add('Change the end of access', 'departure.date', [moment('effective_at', 'When the access ends', { defaultValue: toLocalInput(String(d.effective_at ?? '')) }), reason], { primary: false }), <Action key="stay" label="The employee stays" variant="quiet" operation="departure.date" base={{ ...base, cancel: true }} fields={[reason]} />);
      break;
    }
    case 'letter_in':
      if (open && can.owner && !d.checked_at) main.push(add('Confirm route and date', 'letter.accept', [moment('answer_by', 'Answer by', { required: false, defaultValue: toLocalInput(c.due_at) }), check('no_answer', 'No answer is needed'), note('Reason when no answer is needed', false, 'reason')], { description: 'If it belongs to somebody else, use “Name another owner”.' }));
      if (open && can.owner && d.checked_at) main.push(<Action key="answer" label="Write the answer" variant="primary" operation="letter.draft" base={{ answers_id: c.id }} redirectTo="/office/cases/{case_id}" fields={await letterFields(undefined, c)} />);
      break;
    case 'letter_out':
      if ((open || returned) && can.owner && !d.approved_at) { if (open) main.push(<Action key="submit" label="Send for release" variant="primary" operation="letter.submit" base={base} confirm={d.signature === false ? 'Send this version for release?' : 'Send this version to the authorized signatory?'} />); main.push(add(returned ? 'Attach a corrected version' : 'Change', 'letter.draft', await letterFields(c), { primary: returned })); }
      if (can.doc && d.approved_at && (open || (out && d.failed_at))) main.push(add(d.failed_at ? 'Send again' : 'Record the sending', 'letter.send', [text('method', 'How it was sent', '', { required: true, help: 'For example courier, post, email or by hand.' }), text('tracking', 'Tracking or registration number'), moment('sent_at', 'Sent at', { required: false, help: 'Empty means now.' }), file('Signed letter as sent', { required: d.signature !== false })]));
      if (can.doc && out && !d.failed_at) main.push(<Action key="yes" label="It was delivered" variant="primary" operation="letter.delivered" base={{ ...base, delivered: true }} fields={[moment('at', 'Received at'), text('text', 'Proof', '', { required: true, help: 'Who received it, and how you know.' }), resultField('Proof of delivery', 'For example a stamped copy, a courier receipt or the confirmation of the reader.')]} />, <Action key="no" label="It did not arrive" operation="letter.delivered" base={{ ...base, delivered: false }} fields={[moment('at', 'When'), note('What happened', true, 'text')]} />);
      break;
    case 'meeting': {
      const mine = c.attendees?.find((a) => a.id === c.me), started = Date.parse(String(d.at)) < Date.now(), chair = d.chair_id === c.me, last = c.notes?.find((n) => n.kind === 'minutes');
      if (open && mine && !started && c.owner_id !== c.me) main.push(<Action key="yes" label="I will come" variant={mine.answer === 'yes' ? 'secondary' : 'primary'} operation="meeting.answer" base={{ ...base, answer: 'yes' }} />, <Action key="no" label="I cannot come" operation="meeting.answer" base={{ ...base, answer: 'no' }} fields={[note('Why', true, 'note')]} />);
      if (checkState && chair && last) main.push(yes('Confirm the minutes', 'minutes.confirm', { minutes_id: last.id }, 'Confirm the minutes? Their actions become work requests.'), <Action key="back" label="Return them" operation="minutes.confirm" base={{ ...base, minutes_id: last.id, accept: false }} fields={[note('What must change', true, 'reason')]} />);
      if ((open || checkState) && started && (can.owner || chair || (can.doc && mine))) main.push(add(last ? 'Correct the minutes' : 'Write the minutes', 'minutes.save', [
        { name: 'present', label: 'Who was there', type: 'multiselect', options: (c.attendees ?? []).map((a) => ({ value: a.id, label: a.name })), defaultValue: (c.attendees ?? []).filter((a) => (last ? a.present : a.answer !== 'no')).map((a) => a.id) }, text('decisions', 'Decisions', last?.text, { type: 'textarea', required: true }), text('open_points', 'Open points', String(last?.data.open_points ?? ''), { type: 'textarea' }),
        { name: 'actions', label: 'Proposed work', type: 'rows', columns: [{ name: 'title', label: 'What' }, { name: 'result', label: 'Expected result' }, { name: 'person_id', label: 'Who', options: await people(), optional: true }, { name: 'due_on', label: 'Until', type: 'date', optional: true }], defaultRows: (last?.data.actions as Array<Record<string, string>> | undefined) ?? [], help: 'It becomes work only after the chair confirms the minutes and the lead accepts it.' }, file('Notes or photo of the board')], { primary: !last }));
      if (open && can.owner && !started) more.push(add('Change the meeting', 'meeting.save', await meetingFields(c), { primary: false, description: 'A new time or place asks everybody again.' }));
      break;
    }
    case 'notice':
      if (returned && can.requester) main.push(add('Correct and send again', 'memo.save', await noticeFields(c.me, c)));
      if (open && c.receipt && !c.receipt.withdrawn_at) {
        if (!c.receipt.acknowledged_at) main.push(<Action key="read" label="I have read it" variant="primary" operation="memo.receive" base={{ ...base, received: true }} confirm="Confirm that you read this notice? It does not mean that you agree with it." />);
        main.push(<Action key="ask" label="Ask a question" operation="memo.receive" base={base} fields={[note('Your question', true, 'question')]} />);
      }
      if (open && can.leads) more.push(<Action key="close" label="End this notice" variant="quiet" operation="memo.close" base={base} fields={[reason]} />);
      break;
    case 'travel':
      if (returned && can.subject) main.push(add('Correct and send again', 'travel.request', await travelFields(c)));
      if (open && can.subject) main.push(add('Report the result', 'travel.report', [note('What came out of it', true, 'text'), pick('reached', 'Was the purpose reached?', choose({ yes: 'Yes', partly: 'Partly', no: 'No' }), { required: true }), ...(Number(d.cost) > 0 ? [check('no_cost', 'It cost the company nothing in the end')] : []), file('Report or proof')]));
      if ((open || checkState) && c.choices?.length) main.push(<Action key="money" label="Link money to this trip" operation="travel.money" base={base} fields={[pick('money', 'Advance or expense', c.choices, { required: true })]} />);
      if (checkState && !can.subject && (can.supervises || can.acc)) main.push(add('Close the trip', 'travel.close', [note('Note', false)]));
      break;
    case 'supplies':
      if (can.store && (open || out) && !d.issue_id) {
        if (c.batches?.length) main.push(add('Hand it out', 'supplies.give', [pick('from', 'From', c.batches, { required: true }), number('quantity', 'Quantity', Number(d.quantity)), pick('purpose', 'For', choose({ consumption: 'It is used up', loan: 'It comes back' }), { required: true, defaultValue: 'consumption' }), day('due_on', 'Return by', '', { showIf: { field: 'purpose', equals: 'loan' } }), note('Note', false, 'note', 'Needed when you give another item than asked.')]));
        if (open) main.push(add('It must be bought', 'supplies.buy', [text('specification', 'Exact description', String(d.description ?? c.item ?? ''), { required: true }), number('quantity', 'Quantity', Number(d.quantity)), pick('location_id', 'Deliver to', await choices('places'), { required: true })], { primary: !c.batches?.length, description: 'This starts a purchase request. It follows the normal approval.' }));
      }
      if (checkState && can.requester) main.push(add('Confirm what I received', 'supplies.receive', [number('quantity', 'Received', Number(c.waiting ?? d.quantity)), note('What is missing', false)]));
      break;
    case 'support':
      if (can.it && (open || out)) main.push(add('Record a step', 'support.step', [pick('state', 'What next', choose({ check: 'It is solved', outside: 'I wait for somebody outside', open: 'I continue working on it' }), { required: true }), note('What you did', true, 'text'), text('waiting_for', 'Waiting for', '', { showIf: { field: 'state', equals: 'outside' } }), moment('next_check_at', 'Follow up on', { required: false, showIf: { field: 'state', equals: 'outside' } })]));
      if (checkState && can.requester) main.push(<Action key="ok" label="It works" variant="primary" operation="support.confirm" base={{ ...base, works: true }} />, <Action key="no" label="It still does not work" operation="support.confirm" base={{ ...base, works: false }} fields={[note('What happens', true, 'text')]} />);
      break;
    case 'errand':
      if (c.visit_cases?.length && can.owner && (open || out)) {
        main.push(<Action key="visit" label="Record a visit" variant="primary" operation="errand.visit" description="One visit can serve several cases. One receipt stays one expense, shared between them." fields={[
          text('office', 'Office', String(d.office ?? ''), { required: true }), moment('at', 'When'), { name: 'cases', label: 'Cases this visit served', type: 'rows', required: true, columns: [{ name: 'case_id', label: 'Case', options: c.visit_cases }, { name: 'outcome', label: 'Outcome' }, { name: 'next_check_at', label: 'Follow up on', type: 'date', optional: true }], defaultRows: [{ case_id: c.id }] },
          number('amount', 'Cost (ETB)', undefined, { required: false, help: 'Leave it empty when it cost nothing.' }), pick('advance_id', 'Paid from', c.my_advances ?? [], { help: 'Leave it empty when you paid with your own money.' }), text('supplier', 'Paid to'), text('receipt_no', 'Receipt number'), pick('method', 'How you paid', choose(METHODS), { defaultValue: 'cash' }), file('Receipt or paper from the office', { cls: 'FILE.C04' })]} />);
        if (out) main.push(add('Report the result', 'errand.done', [note('What came back', true, 'text'), resultField('Paper that shows the result', 'The stamped copy, the answer or the certificate.')], { primary: false }));
        more.push(add('Ask for a higher cost limit', 'errand.extra', [number('amount', 'Extra amount (ETB)', undefined, { help: `The limit is ${d.limit ? `ETB ${fmtNumber(Number(d.limit))}` : 'not set'} now.` }), reason], { primary: false }));
      }
      if (checkState && (can.requester || can.mgt)) main.push(yes('Confirm the result', 'errand.done'), back('Something is missing', 'errand.done'));
      break;
    case 'duty':
      if (open && (can.owner || can.backup)) main.push(add('Report it as done', 'duty.done', [note('What you did', true, 'text'), file('Proof', { required: d.needs_paper === true })]));
      if (checkState && (can.process_owner || can.mgt)) main.push(yes('Confirm', 'duty.done'), back('It is not complete', 'duty.done'));
      break;
  }

  const priv = ['leave', 'hiring', 'onboarding', 'probation', 'departure', 'correction', 'transfer'].includes(c.kind);
  if (['whole', 'own'].includes(c.reach)) more.push(<Action key="note" label="Add a note" operation="office.note" base={base} fields={[note('Note', true, 'text'), priv ? personal('File') : file('File')]} />);
  if ((can.leads || (c.kind === 'support' && can.it)) && !can.subject && c.kind !== 'notice') more.push(<Action key="assign" label="Name another owner" operation="office.assign" base={base} fields={[person('owner_id', 'Owner', '', { excludePersonIds: c.person_id ? [c.person_id] : [] }), person('backup_id', 'Backup', c.backup_id, { required: false }), reason]} />);
  if (can.leads && ['letter_in', 'letter_out', 'support', 'errand', 'supplies', 'duty', 'onboarding'].includes(c.kind)) more.push(<Action key="due" label="Change the due date" operation="office.due" base={base} description="The first date stays in the history." fields={[moment('due_at', 'New date', { defaultValue: toLocalInput(c.due_at) }), reason]} />);
  const mayCancel = c.kind === 'duty' ? can.mgt || can.process_owner : can.requester || can.leads;
  if (mayCancel && ['letter_in', 'letter_out', 'meeting', 'travel', 'supplies', 'support', 'errand', 'duty', 'correction'].includes(c.kind) && !d.sent_at && !d.issue_id) more.push(<Action key="cancel" label={c.kind === 'meeting' ? 'Cancel the meeting' : 'Cancel'} variant="quiet" operation="office.cancel" base={base} fields={[reason, ...(c.trips?.length ? [check('trips_done', 'The papers of the visits are filed')] : [])]} />);
  return { main, more };
}
