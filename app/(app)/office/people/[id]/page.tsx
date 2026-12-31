import { notFound } from 'next/navigation';
import { fmtDate, fmtDateTime } from '@/lib/format';
import { getMe } from '@/lib/session';
import { read } from '@/lib/core/queries';
import { DUTY_KINDS, MOVE_KINDS, PAPER_KINDS, type StaffFile } from '@/lib/office';
import { choose } from '@/lib/stock';
import { Action } from '@/components/action';
import { ITEM, person } from '@/components/contracts/shared';
import { DocRef, note, pick, text } from '@/components/engineering/shared';
import { day, isId, number } from '@/components/stock/shared';
import { paperFields, personal } from '@/components/office/fields';
import { amountOf, Balances, CaseRow } from '@/components/office/shared';
import { Empty, Facts, PageHeader, Section, Split, StateBadge } from '@/components/ui/display';

export const metadata = { title: 'Staff file' };

export default async function StaffFilePage({ params }: { params: Promise<{ id: string }> }) {
  const { id: raw } = await params;
  const id = raw === 'me' ? (await getMe()).person.id : raw;
  const d = isId(id) ? await read<StaffFile | null>('office_staff_file', { p_person: id }) : null;
  if (!d) notFound();
  const mgt = d.can.mgt, base = { person_id: d.id };
  return (
    <>
      <div><PageHeader back={{ href: '/office?view=people', label: 'People and office' }} kicker={<><span className="num">{d.ref}</span> · Staff file</>} title={d.name} actions={<>
        {mgt || d.me ? <Action label="Add a paper" variant="primary" operation="staff.paper" base={base} description={mgt ? 'Without a file it becomes a request to the employee.' : 'Management checks the original.'} fields={paperFields({ required: !mgt, date: mgt })} /> : null}
        {mgt && !d.me ? <Action label="Change balance" operation="leave.balance" base={base} description="Every entry stays. A mistake is corrected by a second entry." disabledReason={d.types.length ? null : 'Confirm a leave rule first.'} fields={[pick('type_code', 'Leave', d.types, { required: true }), pick('kind', 'What', choose({ opening: 'Opening balance', addition: 'Add', adjustment: 'Correct (plus or minus)' }), { required: true }), number('amount', 'Amount'), day('effective_on', 'Valid from'), note('Source or reason', true, 'basis'), personal('Proof')]} /> : null}
        {mgt ? <Action label="Name the supervisor" operation="staff.profile" base={base} fields={[person('supervisor_id', 'Supervisor', d.supervisor_id, { required: false, excludePersonIds: [d.id], help: 'Without a name, the lead of the division decides.' }), text('location', 'Place of work', d.location), note('Reason', true, 'reason')]} /> : null}
      </>} /></div>
      <Split side={<>
        <Section title="Details" className="mb-5"><Facts items={[['Job title', d.job_title], ['Division', d.division], ['Supervisor', d.supervisor], ['Place of work', d.location], ['Phone', d.phone], ['Email', d.email], ['First day', d.started_on || d.starts_on ? fmtDate(d.started_on ?? d.starts_on) : null], ['Access ends', d.access_ends_at ? fmtDateTime(d.access_ends_at) : null], ['Roles', d.roles.length ? d.roles.map((r) => `${r.role}${r.name ? ` (${r.name})` : ''}`).join(', ') : 'Employee']]} /></Section>
        {d.balances ? <Section title="Leave" className="mb-5"><Balances rows={d.balances} />
          {d.moves?.length ? <details><summary className="tap flex min-h-11 cursor-pointer items-center px-4 text-sm font-semibold text-brand">Every entry</summary>{d.moves.map((m, i) => <p key={i} className={ITEM}><span className="num">{fmtDate(m.on)}</span> {MOVE_KINDS[m.kind]} <strong className="num">{['use', 'reserve'].includes(m.kind) ? '-' : ''}{amountOf(m.amount, m.unit)}</strong> <span className="text-muted">{m.basis}{m.by ? `, ${m.by}` : ''}</span></p>)}</details> : null}</Section> : null}
      </>}>
        {d.papers ? <Section id="papers" title="Papers" count={d.papers.length} className="mb-5">{d.papers.length ? d.papers.map((p) => (
          <div key={p.id} className={ITEM}>
            <div className="flex flex-wrap items-start justify-between gap-2"><div><p className="num text-muted">{p.ref} · {PAPER_KINDS[p.kind]}</p><p className="font-semibold">{p.title}</p>{p.document ? <DocRef doc={p.document} files /> : null}
              <p className="text-muted">{[p.expires_on ? `Valid until ${fmtDate(p.expires_on)}` : null, p.state === 'missing' && p.due_on ? `Needed by ${fmtDate(p.due_on)}` : null, p.verified_by && p.state === 'verified' ? `Checked by ${p.verified_by}: ${p.basis}` : null, p.note].filter(Boolean).join(' · ')}</p></div><StateBadge kind="paper" state={p.state} /></div>
            <div className="mt-2 flex flex-wrap gap-2 empty:hidden">
              {['missing', 'returned'].includes(p.state) && (d.me || mgt) ? <Action size="sm" variant="primary" label="Attach the paper" operation="staff.paper" base={{ paper_id: p.id }} fields={[personal('The paper', { required: true, help: 'Only the employee and management can open it.' }), day('expires_on', 'Valid until', p.expires_on), note('Note', false)]} /> : null}
              {p.state === 'submitted' && mgt && !d.me && !p.mine ? <Action size="sm" variant="primary" label="Check" title={p.title} operation="staff.check" base={{ paper_id: p.id, outcome: 'verified' }} fields={[text('basis', 'How you checked it', '', { required: true, help: 'For example: original seen.' }), day('valid_from', 'Valid from'), day('expires_on', 'Valid until', p.expires_on), text('notice_days', 'Remind this many days before the end', p.notice_days, { type: 'number' }), pick('replaces_id', 'Replaces', d.papers!.filter((x) => x.state === 'verified' && x.kind === p.kind).map((x) => ({ value: x.id, label: `${x.ref} ${x.title}` })))]} /> : null}
              {['submitted', 'missing', 'returned'].includes(p.state) && mgt && !d.me ? <>{p.state === 'submitted' && !p.mine ? <Action size="sm" label="Return" operation="staff.check" base={{ paper_id: p.id, outcome: 'returned' }} fields={[note('What is wrong')]} /> : null}{p.state === 'submitted' && p.mine ? null : <Action size="sm" variant="quiet" label="Not needed" operation="staff.check" base={{ paper_id: p.id, outcome: 'not_needed' }} fields={[note('Why')]} />}</> : null}
            </div>
          </div>)) : <Empty>No paper is filed yet.</Empty>}</Section> : null}
        <Section title="Cases" count={d.cases.length} className="mb-5">{d.cases.length ? d.cases.map((c) => <CaseRow key={c.id} x={c} />) : <Empty>No case yet.</Empty>}</Section>
        {d.duties ? <Section title="Open duties" count={d.duties.length}>{d.duties.length ? d.duties.map((x, i) => <p key={i} className={ITEM}><span className="text-muted">{DUTY_KINDS[x.kind] ?? x.kind}{x.ref ? ` ${x.ref}` : ''}</span> {x.title}{x.due_at ? <span className="num text-muted"> · due {fmtDate(x.due_at)}</span> : null}</p>) : <Empty>Nothing open is in this name.</Empty>}</Section> : null}
      </Split>
    </>
  );
}
