import type { ReactNode } from 'react';
import { fmtDate, fmtDateTime, fmtNumber } from '@/lib/format';
import { choose } from '@/lib/stock';
import { CHOICE, SEVERITY, SEVERITY_SHORT, type Check, type DefectBrief, type LoadBrief } from '@/lib/rollout';
import { Action, type FieldSpec, type Option } from '@/components/action';
import { check, moment, person } from '@/components/contracts/shared';
import { DocRef, note, pick, text } from '@/components/engineering/shared';
import { file } from '@/components/office/fields';
import { Badge, Facts, Row, RowLink, StateBadge } from '@/components/ui/display';

/** Test reports and proof are kept with the software releases of the company. */
export const proof = (label = 'Report or screen copy') => file(label, { cls: 'FILE.C11' });
export const minutes = (n: number) => (n < 60 ? `${n} min` : `${Math.floor(n / 60)} h${n % 60 ? ` ${n % 60} min` : ''}`);
export const count = (n: number, one: string, many = `${one}s`) => `${fmtNumber(n)} ${n === 1 ? one : many}`;
export const isLate = (i: Check) => Boolean(i.due_at && i.included && ['open', 'returned', 'done', 'none', 'old', 'fail', 'blocked'].includes(i.state) && Date.parse(i.due_at) < Date.now());

export function defectFields(): FieldSpec[] {
  return [
    pick('severity', 'How severe', choose(SEVERITY), { required: true }), text('title', 'What is wrong', '', { required: true }), text('affected', 'Which work or records', '', { required: true }), text('role_used', 'Signed in as', '', { required: true, placeholder: 'For example: engineer' }),
    note('What should happen', true, 'expected'), note('What happened', true, 'actual'), note('What it means for the work', true, 'impact'), text('evidence', 'Where the proof is'), person('owner_id', 'Who repairs it'), moment('next_review_at', 'Next review'),
  ];
}

export function CheckButtons({ i, release }: { i: Check; release: string }) {
  const base = { release_id: release, item_id: i.id, version: i.version }, c = i.can;
  if (!Object.values(c).some(Boolean)) return null;
  return (
    <div className="mt-3 flex flex-wrap gap-2 empty:hidden">
      {c.check ? <><Action label="Accept" size="sm" variant="primary" operation="rollout.check" base={{ ...base, accept: true }} title={i.title} description="You looked at the evidence yourself." fields={[note('Note', false)]} /><Action label="Send back" size="sm" operation="rollout.check" base={{ ...base, accept: false }} title={i.title} fields={[note('What is missing')]} /></> : null}
      {c.done && !c.check ? <Action label={i.kind === 'batch' ? 'Confirm the sources' : 'Record evidence'} size="sm" operation="rollout.done" base={base} title={i.title} description={i.kind === 'batch' ? 'Every source is loaded, linked or explained. Include relations, access and originals, not only the counts.' : i.detail} fields={[
        note('What was done and where the proof is', true, 'evidence'), ...(i.code === 'RV05' ? [pick('choice', 'How it continues', choose(CHOICE), { required: true })] : []), moment('happened_at', 'When, if not now', { required: false }), person('checker_id', i.code === 'RV05' ? 'The other manager' : 'Who checks it', '', { help: 'Not yourself.' }), proof(),
      ]} /> : null}
      {c.agree ? <Action label="Agree to leave it out" size="sm" variant="primary" operation="rollout.agree" base={base} title={i.title} confirm={`${i.reason ?? ''} Instead: ${i.route ?? ''}`} /> : null}
      {c.include ? <Action label="Bring it back in" size="sm" operation="rollout.include" base={base} title={i.title} confirm="The release gets a new revision." /> : null}
      {c.leave_out ? <Action label="Leave out" size="sm" variant="quiet" operation="rollout.leave_out" base={base} title={`Leave out: ${i.title}`} description="A manager must agree. The release gets a new revision." fields={[note('Why it is outside this release', true, 'reason'), note('How this work continues instead', true, 'route')]} /> : null}
    </div>
  );
}

const Points = ({ rows }: { rows: string[] }) => <ul className="mt-1 list-disc space-y-0.5 pl-5">{rows.map((b) => <li key={b}>{b}</li>)}</ul>;

/** One check with its evidence, who did it and who looked at it. */
export function CheckItem({ i, release, blocks = [], elsewhere, children }: { i: Check; release: string; blocks?: string[]; elsewhere?: boolean; children?: ReactNode }) {
  const late = isLate(i);
  return (
    <Row emphasis={!elsewhere && (i.can.check || i.can.agree)}>
      <div className="flex flex-wrap items-start justify-between gap-x-4 gap-y-2">
        <div className="min-w-0 flex-1"><p className="text-base leading-snug font-semibold">{i.title}</p><p className="text-muted">{i.detail}</p></div>
        <div className="flex flex-wrap items-center gap-2"><StateBadge kind="ro_check" state={i.included ? i.state : 'out'} />{i.due_at && i.included && i.state !== 'checked' ? <span className={late ? 'num font-semibold text-danger' : 'num text-muted'}>{late ? 'Was due' : 'Due'} {fmtDateTime(i.due_at)}</span> : null}</div>
      </div>
      {!i.included ? <p className="mt-2">{i.reason} <span className="text-muted">Instead: {i.route}. {i.agreed_by ? `Agreed by ${i.agreed_by}.` : `Proposed by ${i.excluded_by}. A manager has not agreed yet.`}</span></p> : null}
      {blocks.length > 3 ? <details className="mt-1"><summary className="tap inline-flex min-h-11 cursor-pointer items-center font-semibold text-danger pointer-fine:min-h-9">{blocks.length} open points</summary><Points rows={blocks} /></details> : blocks.length ? <Points rows={blocks} /> : null}
      {i.evidence ? <p className="mt-2"><span className="font-semibold">{i.done_by}</span>, <span className="num">{fmtDateTime(i.happened_at ?? i.done_at)}</span>: {i.evidence}{i.choice ? ` Choice: ${CHOICE[i.choice]}.` : ''} <DocRef doc={i.document} /></p> : null}
      {i.checked_at ? <p className="text-muted">{i.state === 'returned' ? 'Sent back' : 'Checked'} by {i.checker}, <span className="num">{fmtDateTime(i.checked_at)}</span>{i.check_note ? `: ${i.check_note}` : ''}</p> : i.state === 'done' ? <p className="text-muted">With {i.checker}</p> : i.included && i.owner && i.kind !== 'policy' && i.state !== 'checked' ? <p className="mt-1 text-muted">With {i.owner}</p> : null}
      {children}
      {elsewhere ? null : <CheckButtons i={i} release={release} />}
    </Row>
  );
}

export function DefectRow({ d }: { d: DefectBrief }) {
  const open = ['open', 'fixed'].includes(d.state), late = open && Date.parse(d.next_review_at) < Date.now();
  return <RowLink href={`/rollout/problems/${d.id}`} emphasis={open && ['S1', 'S2'].includes(d.severity)} refText={d.ref} title={d.title} meta={<><span>{SEVERITY_SHORT[d.severity]}</span>{d.holder ? <span>With {d.holder}</span> : null}</>}
    right={<><StateBadge kind="ro_defect" state={d.state} />{d.state === 'accepted' && d.until ? <span className="num text-muted">Until {fmtDate(d.until)}</span> : open ? <span className={late ? 'num font-semibold text-danger' : 'num text-muted'}>Review {fmtDateTime(d.next_review_at)}</span> : null}</>} />;
}

export function LoadRow({ l }: { l: LoadBrief }) {
  const c = l.counts;
  return <RowLink href={l.open ? `/rollout/imports/${l.id}` : null} refText={l.ref} title={`${l.batch}: ${l.source}`} meta={<><span className="num">{count(c.rows, 'row')}</span>{c.held + c.new ? <span className="num font-semibold text-danger">{c.held + c.new} held</span> : null}{l.state === 'loaded' ? <span className="num">{c.loaded} loaded, {c.same} already here, {c.omitted} left out</span> : null}<span>Reviewed by {l.reviewer}</span></>}
    right={<><StateBadge kind="ro_load" state={l.state} /><span className="num text-muted">{fmtDateTime(l.at)}</span></>} />;
}

export function AttemptButton({ item, release, variant = 'primary' }: { item: Check; release: string; variant?: 'primary' | 'secondary' }) {
  return <Action label={item.attempts ? 'Record another attempt' : 'Record an attempt'} variant={variant} operation="rollout.attempt" base={{ release_id: release, item_id: item.id }} title={item.title} description={`${item.detail} Expected: ${item.expect}`} fields={[
    text('role_used', 'Signed in as', '', { required: true, placeholder: 'For example: accountant' }), note('Start: records and values used', true, 'start_values'), note('What was done', true, 'action'), note('What happened', true, 'actual'),
    pick('outcome', 'Result', [{ value: 'pass', label: 'Passed' }, { value: 'fail', label: 'Failed' }, { value: 'blocked', label: 'Could not run' }], { required: true }),
    check('refused', 'The system had to refuse this action'), text('refusal', 'The reason the system gave', '', { showIf: { field: 'refused', equals: true } }), check('no_trace', 'No entry or message was left behind', { showIf: { field: 'refused', equals: true } }),
    text('evidence', 'Where the proof is', '', { required: true }), proof(), moment('performed_at', 'When, if not now', { required: false }), person('reviewer_id', 'Who reviews it', '', { help: 'Not yourself.' }),
  ]} />;
}

export function AssignButton({ items, release }: { items: Check[]; release: string }) {
  const open = items.filter((i) => i.included && i.kind !== 'policy' && !['checked', 'passed', 'done'].includes(i.state) && !['CT07', 'CT08'].includes(i.code));
  if (!open.length) return null;
  const options: Option[] = open.map((i) => ({ value: i.code, label: `${i.code} ${i.title} (${i.owner ?? 'nobody'})` }));
  return <Action label="Name an owner" size="sm" operation="rollout.assign" base={{ release_id: release }} description="A new owner keeps the due date unless you enter another one." fields={[{ name: 'codes', label: 'Checks', type: 'multiselect', required: true, options }, person('owner_id', 'Owner'), moment('due_at', 'Due, if it changes', { required: false })]} />;
}

export { Badge, Facts };

export type ReleaseValues = Partial<Record<'title' | 'scope' | 'build' | 'coordinator_id' | 'backup_id' | 'restrictions' | 'stop_conditions' | 'database_version' | 'configuration' | 'dataset', string | null>>;
export function releaseFields(r?: ReleaseValues): FieldSpec[] {
  const v = (k: keyof ReleaseValues) => r?.[k] ?? '';
  const area = (name: keyof ReleaseValues, label: string, required = false, help?: string): FieldSpec => ({ name, label, type: 'textarea', required, help, defaultValue: v(name) });
  return [
    text('title', 'Name', v('title'), { required: true }), area('scope', 'What it covers', true, 'The kinds of work, the places and the people.'),
    text('build', 'Software version', v('build'), { required: true }), text('database_version', 'Database version', v('database_version')), text('configuration', 'Settings version', v('configuration')), text('dataset', 'Set of data', v('dataset')),
    person('coordinator_id', 'Coordinator', v('coordinator_id'), { help: 'One person. Not a team and not "Admin".' }), person('backup_id', 'Backup', v('backup_id')), area('restrictions', 'Known restrictions', false, 'Write "None" if there are none.'), area('stop_conditions', 'What stops the release'),
    ...(r ? [note('Reason for the change', true, 'reason')] : []),
  ];
}
