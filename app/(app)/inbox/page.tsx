import Link from 'next/link';
import type { Metadata } from 'next';
import { Bell, Info, ListTodo, Stamp, TriangleAlert } from 'lucide-react';
import { getMe } from '@/lib/session';
import { createClient } from '@/lib/supabase/server';
import { dayInCompanyTz, fmtDateTime, fmtDay, fmtRelative } from '@/lib/format';
import { openRequestHrefs } from '@/lib/decisions';
import { subjectHref } from '@/lib/labels';
import { Action } from '@/components/action';
import { LinkPending } from '@/components/link-pending';
import { SettledList } from '@/components/motion/settled-list';
import { Badge, Empty, PageHeader, Section, Tabs } from '@/components/ui/display';
import { cn } from '@/lib/utils';

export const metadata: Metadata = { title: 'Inbox' };

type Item = {
  id: string; kind: string; title: string; body: string | null; subject_type: string | null; subject_id: string | null; subject_ref: string | null;
  hint: string | null; due_at: string | null; state: string; created_at: string;
};
const KIND: Record<string, { label: string; tone: 'gold' | 'danger' | 'warn' | 'info' | 'neutral' }> = {
  action: { label: 'Action', tone: 'gold' }, decision: { label: 'Decision', tone: 'gold' }, alert: { label: 'Alert', tone: 'danger' },
  escalation: { label: 'Escalation', tone: 'danger' }, reminder: { label: 'Reminder', tone: 'warn' }, info: { label: 'For information', tone: 'neutral' },
};
const ICON: Record<string, typeof Info> = { action: ListTodo, decision: Stamp, alert: TriangleAlert, escalation: TriangleAlert, reminder: Bell, info: Info };
const DISC = { gold: 'bg-gold-soft text-gold-ink', danger: 'bg-danger-soft text-danger', warn: 'bg-warn-soft text-warn', info: 'bg-info-soft text-info', neutral: 'bg-sunken text-muted' };

export default async function InboxPage({ searchParams }: { searchParams: Promise<{ view?: string }> }) {
  const sp = await searchParams;
  const view = sp.view === 'done' ? 'done' : 'open';
  const me = await getMe();
  const supabase = await createClient();
  const requestAt = await openRequestHrefs();
  const { data, error } = await supabase
    .from('inbox_items')
    .select('id, kind, title, body, subject_type, subject_id, subject_ref, hint, due_at, state, created_at')
    .eq('recipient_id', me.person.id)
    .in('state', view === 'open' ? ['open', 'read'] : ['resolved', 'withdrawn'])
    .order('created_at', { ascending: false })
    .limit(150);
  if (error) throw new Error(error.message);
  const loaded = (data ?? []) as Item[];
  const unread = loaded.filter((i) => i.state === 'open');
  // one matter can bring the same notice for each of its steps: it is shown once, the newest, and dismissed together
  const at = (i: Item) => (i.subject_type === 'approval' && i.subject_id ? requestAt(i.subject_id) : subjectHref(i.subject_type, i.subject_id, i.hint));
  const same = new Map<string, Item & { ids: string[] }>();
  for (const i of loaded) {
    const key = [i.kind, i.title, i.body, at(i), i.due_at, i.state === 'withdrawn', dayInCompanyTz(i.created_at)].join('|'), seen = same.get(key);
    if (!seen) same.set(key, { ...i, ids: [i.id] });
    else { seen.ids.push(i.id); if (i.state === 'open') seen.state = 'open'; }
  }
  const items = [...same.values()];
  const now = new Date();
  const today = dayInCompanyTz(now), yesterday = dayInCompanyTz(new Date(now.getTime() - 86400000));
  const days = [...new Set(items.map((i) => dayInCompanyTz(i.created_at)))].map((day) => ({ day, title: day === today ? 'Today' : day === yesterday ? 'Yesterday' : fmtDay(day), items: items.filter((i) => dayInCompanyTz(i.created_at) === day) }));

  return (
    <>
      <div>
        <PageHeader
          title="Inbox"
          actions={view === 'open' && unread.length ? <Action label="Mark all as read" operation="inbox.mark" base={{ state: 'read' }} variant="secondary" /> : undefined}
        >
          <p className="mt-2 max-w-2xl text-sm text-muted">
            Notices about work and decisions. Reading a notice does not complete anything: an action or decision leaves this list when the work itself is done.
          </p>
        </PageHeader>
      </div>
      <Tabs current={view} tabs={[{ key: 'open', label: 'Open', href: '/inbox', count: unread.length }, { key: 'done', label: 'Closed', href: '/inbox?view=done' }]} />
      {items.length === 0 ? <Section><Empty>{view === 'open' ? 'Nothing is waiting for you.' : 'No closed notices yet.'}</Empty></Section> : days.map((d) => (
        <Section key={d.day} title={d.title} count={d.items.length} className="mb-5">
          <SettledList>
            {d.items.map((i) => {
              const href = at(i);
              const k = KIND[i.kind] ?? KIND.info, Icon = ICON[i.kind] ?? Info, fresh = i.state === 'open';
              const dismissable = view === 'open' && ['info', 'reminder', 'escalation', 'alert'].includes(i.kind);
              const title = cn('block text-base leading-snug break-words', fresh ? 'font-semibold' : 'text-muted');
              return (
                <div key={i.id} className={cn('group relative flex items-start gap-3 border-b border-rule px-4 py-3.5 text-sm transition-colors duration-100 sm:gap-4 sm:px-5', href ? 'hover:bg-ground active:bg-sunken' : '', fresh ? 'before:absolute before:inset-y-3 before:left-0 before:w-[3px] before:rounded-r-full before:bg-gold' : '')}>
                  <span aria-hidden="true" className={cn('grid size-9 shrink-0 place-items-center rounded-full', fresh ? DISC[k.tone] : DISC.neutral)}><Icon className="size-4.5" /></span>
                  <div className="min-w-0 flex-1">
                    <p className="mb-1 flex flex-wrap items-center gap-x-2 gap-y-1 text-xs text-muted">
                      <Badge tone={fresh ? k.tone : 'neutral'}>{k.label}</Badge>
                      {fresh ? <span className="sr-only">Not read yet.</span> : null}
                      {i.subject_ref ? <span className="num">{i.subject_ref}</span> : null}
                      <span className="num" title={fmtDateTime(i.created_at)}>{fmtRelative(i.created_at, now)}</span>
                      {i.ids.length > 1 ? <span className="num">{i.ids.length} notices</span> : null}
                      {i.state === 'withdrawn' ? <span>No longer needed</span> : null}
                    </p>
                    {href ? <Link href={href} className={cn('rounded-sm after:absolute after:inset-0 focus-visible:outline-none focus-visible:after:outline-2 focus-visible:after:-outline-offset-2 focus-visible:after:outline-focus', title)}>{i.title}<LinkPending /></Link>
                      : <p className={title}>{i.title}</p>}
                    {i.body ? <p className={cn('mt-0.5', fresh ? '' : 'text-muted')}>{i.body}</p> : null}
                    {i.due_at ? <p className={cn('num mt-0.5', view === 'open' && new Date(i.due_at) < now ? 'font-semibold text-danger' : 'text-muted')}>Due {fmtDateTime(i.due_at)}</p> : null}
                  </div>
                  {dismissable ? <div className="relative z-1"><Action label="Dismiss" operation="inbox.mark" base={{ ids: i.ids, state: 'resolved' }} size="sm" variant="quiet" /></div> : null}
                </div>
              );
            })}
          </SettledList>
        </Section>
      ))}
    </>
  );
}
