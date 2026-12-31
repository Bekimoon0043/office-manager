import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDateTime } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { NOTICE_KINDS, type NoticeDetail } from '@/lib/contracts';
import { Action } from '@/components/action';
import { History } from '@/components/decision';
import { DocRef, LINK, note } from '@/components/engineering/shared';
import { Decision } from '@/components/buying/shared';
import { noticeFields } from '@/components/contracts/fields';
import { projectLink, Recipients } from '@/components/contracts/shared';
import { isId } from '@/components/stock/shared';
import { Facts, PageHeader, Section, Split, StateBadge } from '@/components/ui/display';
import { StepPanel } from '@/components/buying/steps';
import { Journey } from '@/components/buying/journey';

export const metadata = { title: 'Notice' };

export default async function NoticePage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = isId(id) ? await read<NoticeDetail | null>('get_com_notice', { p_id: id }) : null;
  if (!d) notFound();
  const { notice: n, can, me } = d;
  const need = d.recipients.filter((r) => r.required && !r.checked_by);
  const toCheck = need.filter((r) => r.provable && r.sender_id !== me.id);
  const step = ({ draft: n.document ? 'Check the letter and the recipients, then ask for the signature.' : 'Attach the letter that will be signed.', returned: 'It was returned. Correct it and ask again.', review: 'An authorized signatory decides.', served: 'Every recipient has it, with checked proof.', cancelled: 'This notice was cancelled.',
    signed: can.check && toCheck.length ? 'Check the proof of delivery.' : need.some((r) => !r.attempts.some((a) => !a.failed)) ? `Send it to ${need.filter((r) => !r.attempts.some((a) => !a.failed)).map((r) => r.name).join(', ')}.` : need.some((r) => !r.provable) ? 'Get the proof of delivery.' : 'Another person checks the proof.' } as Record<string, string>)[n.state];
  return (
    <>
      <PageHeader back={{ href: '/contracts', label: 'Contracts' }} kicker={<><span className="num">{n.ref}{n.revision > 1 ? `, revision ${n.revision}` : ''}</span> · {NOTICE_KINDS[n.kind]} · {projectLink(n.project_id, n.project)}</>} title={n.title} state={<StateBadge kind="com_notice" state={n.state} />} />
      <Journey kind="com_notice" state={n.state} history={d.history} />
      <StepPanel text={step} reviews={[d.review]} decide="Read the letter and sign it, or return it." wait={n.state === 'review' ? step : null} idle={['served', 'cancelled'].includes(n.state)} mine={can.edit || (n.state === 'signed' && (can.send || (can.check && toCheck.length > 0)))} to={n.state === 'signed' && need.length > 0 && { href: '#recipients', label: 'Go to the recipients' }}>
        {can.submit && n.document ? <Action label="Ask for the signature" variant="primary" operation="notice.submit" base={{ notice_id: id }} confirm="The letter and the recipients are fixed now. After the signature only a new notice can change them." /> : null}
        {can.edit ? <Action label="Edit" variant={n.document && n.state !== 'returned' ? 'secondary' : 'primary'} operation="notice.save" base={{ notice_id: id }} fields={noticeFields({ project: n.project_id, n, recipients: d.recipients.map((r) => ({ name: r.name, address: r.address, channel: r.channel, proof: r.proof, ...(r.required ? {} : { copy_only: 'true' }) })) })} /> : null}
        {can.cancel ? <Action label="Cancel this notice" variant="danger" operation="notice.cancel" base={{ notice_id: id }} fields={[note('Reason')]} /> : null}
      </StepPanel>
      <Split side={
        <Section title="History" count={d.history.length}><History events={d.history} /></Section>
      }>
        <Decision id="decision" a={d.review} />
        <Section title="Contents" className="mb-5"><p className="border-b border-rule px-4 py-3 whitespace-pre-wrap">{n.facts}</p>{n.unknown ? <p className="border-b border-rule px-4 py-3 text-sm"><span className="font-semibold">Not known yet:</span> {n.unknown}</p> : null}<Facts items={[['Letter', n.document ? <DocRef key="d" doc={n.document} files /> : 'Not attached'], ['Signed', n.signed_at ? `${n.signed_by_name}, ${fmtDateTime(n.signed_at)}` : null], ['Delivered', n.served_at ? fmtDateTime(n.served_at) : null], ['Deadline', n.clock ? <Link key="k" className={LINK} href={`/contracts/deadlines/${n.clock.id}`}>{n.clock.title}{n.clock.due_at ?? n.clock.earliest_at ? `, ${fmtDateTime(n.clock.due_at ?? n.clock.earliest_at)}` : ''}</Link> : null], ['About', n.event_id ? <Link key="e" className={LINK} href={`/contracts/events/${n.event_id}`}>{n.event}</Link> : null], ['Contract', <Link key="c" className={LINK} href={`/contracts/${n.contract_id}`}>{n.contract}</Link>], ['Prepared by', n.created_by_name]]} /></Section>
        <Section id="recipients" title="Recipients" count={d.recipients.length} className="mb-5"><Recipients rows={d.recipients} project={n.project_id} cls="FILE.A06" me={me.id} can={{ send: can.send && n.state === 'signed', check: can.check }} /></Section>
      </Split>
    </>
  );
}
