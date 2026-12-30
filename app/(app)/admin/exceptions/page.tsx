import Link from 'next/link';
import type { Metadata } from 'next';
import { redirect } from 'next/navigation';
import { getMe } from '@/lib/session';
import { peopleNames } from '@/lib/data';
import { createClient } from '@/lib/supabase/server';
import { fmtDateTime, fmtRelative } from '@/lib/format';
import { subjectHref } from '@/lib/labels';
import { Action } from '@/components/action';
import { Empty, PageHeader, Section, Tabs } from '@/components/ui/display';
import { SettledList } from '@/components/motion/settled-list';

export const metadata: Metadata = { title: 'Exceptions' };

export default async function ExceptionsPage({ searchParams }: { searchParams: Promise<{ view?: string }> }) {
  const sp = await searchParams;
  const view = sp.view === 'resolved' ? 'resolved' : 'open';
  const me = await getMe();
  if (!(me.is_mgt || me.is_it || me.is_aud)) redirect('/');
  const supabase = await createClient();
  const names = await peopleNames();
  const { data, error } = await supabase
    .from('exceptions')
    .select('id, kind, subject_type, subject_id, subject_ref, summary, action_needed, owner_id, state, opened_at, resolved_at, resolved_by, resolution')
    .eq('state', view).order('opened_at', { ascending: view === 'open' }).limit(200);
  if (error) throw new Error(error.message);
  const rows = data ?? [];
  const now = new Date();
  return (
    <>
      <div>
        <PageHeader back={{ href: '/admin', label: 'Administration' }} title="Exceptions">
          <p className="mt-2 max-w-2xl text-sm text-muted">Situations the platform cannot settle by itself: work whose owner left, a decision nobody is free to take, a report that was not produced. Each stays open until someone resolves it.</p>
        </PageHeader>
      </div>
      <Tabs current={view} tabs={[{ key: 'open', label: 'Open', href: '/admin/exceptions', count: view === 'open' ? rows.length : undefined }, { key: 'resolved', label: 'Resolved', href: '/admin/exceptions?view=resolved' }]} />
      <Section>
        {rows.length === 0 ? <Empty>{view === 'open' ? 'No open exceptions.' : 'No resolved exceptions yet.'}</Empty> : (
          <SettledList>
            {rows.map((e) => {
              const href = subjectHref(e.subject_type as string | null, e.subject_id as string | null);
              return (
                <div key={e.id as string} className="border-b border-rule px-4 py-3 text-sm">
                  <p className="font-semibold">{e.summary}</p>
                  <p className="text-muted">
                    <span className="num">{e.subject_ref}</span>{e.subject_ref ? ' · ' : ''}opened <span className="num" title={fmtDateTime(e.opened_at as string)}>{fmtRelative(e.opened_at as string, now)}</span> ·{' '}
                    {e.owner_id ? `with ${names.get(e.owner_id as string) ?? 'an owner'}` : <span className="font-semibold text-danger">no owner named</span>}
                  </p>
                  {e.action_needed ? <p>{e.action_needed}</p> : null}
                  {e.state === 'resolved' ? <p className="text-muted">Resolved by {names.get(e.resolved_by as string) ?? 'the platform'} · <span className="num">{fmtDateTime(e.resolved_at as string)}</span> · {e.resolution}</p> : null}
                  <div className="mt-2 flex flex-wrap gap-2 empty:hidden">
                    {href ? <Link href={href} className="inline-flex min-h-11 items-center text-sm font-semibold text-brand underline-offset-4 hover:underline">Open the record</Link> : null}
                    {e.state === 'open' && me.is_mgt ? (
                      <>
                        <Action label={e.owner_id ? 'Change owner' : 'Name owner'} operation="exception.assign" base={{ exception_id: e.id }} size="sm" fields={[{ name: 'owner_id', label: 'Owner', type: 'person', required: true }]} />
                        <Action label="Resolve" operation="exception.resolve" base={{ exception_id: e.id }} size="sm" variant="primary" fields={[{ name: 'resolution', label: 'What was done', type: 'textarea', required: true }]} />
                      </>
                    ) : null}
                  </div>
                </div>
              );
            })}
          </SettledList>
        )}
      </Section>
    </>
  );
}
