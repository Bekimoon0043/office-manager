import Link from 'next/link';
import type { Metadata } from 'next';
import { redirect } from 'next/navigation';
import { getMe } from '@/lib/session';
import { read } from '@/lib/core/queries';
import { fmtDateTime } from '@/lib/format';
import { subjectHref } from '@/lib/labels';
import { eventText } from '@/lib/events';
import { readableDocuments } from '@/lib/data';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/form';
import { Empty, PageHeader, Row, Section, Tabs } from '@/components/ui/display';
import { LINK } from '@/components/engineering/shared';
import { Table, Td, Th, Tr } from '@/components/ui/table';

export const metadata: Metadata = { title: 'Audit trail' };

type Trail = {
  events: Array<{ seq: number; at: string; actor: string | null; action: string; subject_type: string | null; subject_id: string | null; subject_ref: string | null; from: string | null; to: string | null; reason: string | null; role: string | null }>;
  refusals: Array<{ at: string; actor: string | null; operation: string; code: string; message: string }>;
};

export default async function AuditPage({ searchParams }: { searchParams: Promise<{ view?: string; action?: string; before?: string }> }) {
  const sp = await searchParams;
  const me = await getMe();
  if (!(me.is_mgt || me.is_aud)) redirect('/admin');
  const view = sp.view === 'refusals' ? 'refusals' : 'events';
  const action = (sp.action ?? '').trim().slice(0, 40);
  const before = sp.before && /^\d+$/.test(sp.before) ? Number(sp.before) : null;
  const t = await read<Trail>('audit_trail', { p_limit: 200, p_before: before, p_action: action || null });
  const last = t.events.at(-1)?.seq;
  // oversight sees that an event happened; the record itself opens only with document access
  const openable = await readableDocuments(t.events.filter((e) => e.subject_type === 'document').map((e) => e.subject_id));
  return (
    <>
      <div>
        <PageHeader back={{ href: '/admin', label: 'Administration' }} title="Audit trail">
          <p className="mt-2 max-w-2xl text-sm text-muted">Every state change is recorded once with who acted, in which role, and why. Rows cannot be edited or deleted. Refused attempts are kept as well.</p>
        </PageHeader>
        {view === 'events' ? (
          <form className="mb-5 flex gap-2" action="/admin/audit" method="get">
            <label htmlFor="action" className="sr-only">Action code starts with</label>
            <Input id="action" name="action" defaultValue={action} placeholder="Action code, for example G06, W15, A06" className="max-w-sm" />
            <Button type="submit" variant="secondary">Filter</Button>
          </form>
        ) : null}
      </div>
      <Tabs current={view} tabs={[{ key: 'events', label: 'Events', href: '/admin/audit' }, { key: 'refusals', label: 'Refused attempts', href: '/admin/audit?view=refusals', count: t.refusals.length }]} />
      {view === 'events' ? (
        <Section>
          {t.events.length === 0 ? <Empty>No events match.</Empty> : (
            <Table label="Recorded events" minWidth="45rem" head={<><Th>When</Th><Th>Who</Th><Th>Action</Th><Th>Record</Th><Th>Change and reason</Th></>}>
              {t.events.map((e) => {
                // a review stays between its three people, so the audit names the action and does not link it
                const href = ['review', 'review_standard', 'ai_answer', 'ai_job', 'ai_intake'].includes(e.subject_type ?? '') ? null : e.subject_type === 'document' && !openable.has(e.subject_id ?? '') ? null : subjectHref(e.subject_type, e.subject_id);
                return (
                  <Tr key={e.seq}>
                    <Td className="num whitespace-nowrap">{fmtDateTime(e.at)}</Td>
                    <Td>{e.actor ?? 'The platform'}{e.role ? <span className="block text-muted">{e.role}</span> : null}</Td>
                    <Td>{eventText(e.action)}<span className="num block text-muted">{e.action}</span></Td>
                    <Td className="num">{href ? <Link className={LINK} href={href}>{e.subject_ref ?? e.subject_type}</Link> : e.subject_ref ?? e.subject_type}</Td>
                    <Td>{e.from || e.to ? `${e.from ?? 'new'} → ${e.to ?? e.from}`.replace(/_/g, ' ') : ''}{e.reason ? <span className="block whitespace-pre-wrap text-muted">{e.reason}</span> : null}</Td>
                  </Tr>
                );
              })}
            </Table>
          )}
          {t.events.length === 200 && last ? <p className="px-4 py-3"><Link className={LINK} href={`/admin/audit?before=${last}${action ? `&action=${encodeURIComponent(action)}` : ''}`}>Older events</Link></p> : null}
        </Section>
      ) : (
        <Section>
          {t.refusals.length === 0 ? <Empty>No refused attempts are recorded.</Empty> : (
            <ul>
              {t.refusals.map((r, i) => (
                <Row as="li" key={i}>
                  <p><span className="font-semibold">{r.actor ?? 'Unknown'}</span> <span className="num text-muted">· {fmtDateTime(r.at)} · {r.operation} · {r.code}</span></p>
                  <p className="text-muted">{r.message}</p>
                </Row>
              ))}
            </ul>
          )}
        </Section>
      )}
    </>
  );
}
