import { read } from '@/lib/session';
import { filingClassOptions } from '@/lib/data';
import type { Kind, Row } from '@/lib/assist';
import { Action } from '@/components/action';
import { DeskRow } from '@/components/assist/shared';
import { note, pick } from '@/components/engineering/shared';
import { Notice, Section } from '@/components/ui/display';

type Data = { rows: Row[]; kinds: Kind[]; can_read: boolean; misfiled: boolean; can_move: boolean; places: Array<{ value: string; label: string }> };

/**
 * The checked details of a record, and the way out when it lies in the wrong place. The actions go to the
 * other actions of the record. `move`: the reader may put a misfiled record right.
 */
export async function documentReadings({ documentId, projectId, classCode }: { documentId: string; projectId: string | null; classCode: string }) {
  const d = await read<Data | null>('document_readings', { p_document: documentId });
  if (!d) return null;
  const move = d.misfiled && d.can_move ? await Promise.all([filingClassOptions('project'), filingClassOptions('company')]) : null;
  return {
    move: Boolean(move),
    notice: d.misfiled ? <Notice tone="danger" title="This record may be in the wrong place">It is closed until document control or management has checked it.</Notice> : null,
    actions: <>
        {d.can_read && !d.misfiled ? <Action label="Read its details" operation="assist.read" base={{ document_id: documentId }} redirectTo="/assist/readings/{job_id}" description="A person checks each detail before it is used." fields={[pick('kind_code', 'What it is', d.kinds.map((k) => ({ value: k.code, label: k.label })), { required: true })]} /> : null}
        {!d.misfiled ? <Action label="It is in the wrong place" operation="assist.misfiled" base={{ document_id: documentId }} description="The record closes at once for everybody except the people named for it and management." fields={[note('Why', true, 'reason')]} /> : null}
        {move ? <Action label="Put it in the right place" variant="primary" operation="assist.move" base={{ document_id: documentId }} description="To open it again without moving it, keep the same project and class." fields={[pick('project_id', 'Project', d.places, { defaultValue: projectId ?? '', help: 'Leave it empty for a company record.' }), pick('filing_class', 'Filed as', [...move[0].map((c) => ({ ...c, label: `Project: ${c.label}` })), ...move[1].map((c) => ({ ...c, label: `Company: ${c.label}` }))], { required: true, defaultValue: classCode }), note('What was checked', true, 'reason')]} /> : null}
    </>,
    rows: d.rows.length ? <Section title="Details read from it" count={d.rows.length} className="mb-5">{d.rows.map((x) => <DeskRow key={x.id} x={x} />)}</Section> : null,
  };
}
