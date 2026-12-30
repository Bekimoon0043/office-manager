import Link from 'next/link';
import { ArrowRight } from 'lucide-react';
import { read } from '@/lib/session';
import { createClient } from '@/lib/supabase/server';
import { fmtDateTime, fmtRelative } from '@/lib/format';
import { subjectHref } from '@/lib/labels';
import { LinkPending } from '@/components/link-pending';
import { AttentionRing } from '@/components/motion/attention-ring';
import { Expandable } from '@/components/motion/expandable';
import { SettledList } from '@/components/motion/settled-list';
import { Button } from '@/components/ui/button';
import { Badge, NextStep, RowLink, Section } from '@/components/ui/display';

type Next = { kind: string; type: string; id: string; ref: string | null; title: string; action: string; detail?: string | null; due_at?: string | null; overdue?: boolean };

const Due = ({ n }: { n: Next }) => (n.due_at ? <span className={n.overdue ? 'num font-semibold text-danger' : 'num text-muted'} title={fmtDateTime(n.due_at)}>Due {fmtRelative(n.due_at)}</span> : null);

/**
 * What this module needs from the reader, from the same ranked list as Home: the first item as the
 * one thing to do, the others under it. Shows nothing when nothing is theirs.
 */
export async function Yours({ types, rest = true }: { /** the start of the record types of this module */ types: string[]; /** false where the page already lists them */ rest?: boolean }) {
  const work = await read<{ next: Next[] }>('my_work');
  // a decision belongs to the module of the record it is about
  const asked = work.next.filter((n) => n.type === 'approval').map((n) => n.id);
  const { data } = asked.length ? await (await createClient()).from('approval_requests').select('id, subject_type').in('id', asked) : { data: [] };
  const about = new Map((data ?? []).map((r) => [r.id as string, r.subject_type as string]));
  const own = work.next.filter((n) => types.some((t) => (n.type === 'approval' ? about.get(n.id) ?? '' : n.type).startsWith(t)) && subjectHref(n.type, n.id));
  if (!own.length) return null;
  const first = own.find((n) => n.overdue) ?? own[0], more = own.filter((n) => n !== first), decide = first.type === 'approval';
  return (
    <>
      <AttentionRing on={decide || first.overdue}>
        <NextStep mine text={decide ? `Decide: ${first.title}` : first.action}>
          <div className="w-full">
            <p className="-mt-2 mb-3 flex flex-wrap items-center gap-x-3 gap-y-1 text-sm">
              {decide ? null : <span className="font-semibold">{first.title}</span>}{first.ref ? <span className="num text-muted">{first.ref}</span> : null}{first.detail ? <span className="text-muted">{first.detail}</span> : null}<Due n={first} />
            </p>
            <Button asChild variant="primary"><Link href={subjectHref(first.type, first.id)!} className="relative">{decide ? 'Open to decide' : 'Open it'}<ArrowRight aria-hidden="true" /><LinkPending /></Link></Button>
          </div>
        </NextStep>
      </AttentionRing>
      {rest && more.length ? (
        <Section className="mb-5"><Expandable summary={<span className="font-semibold">{more.length} more {more.length === 1 ? 'item waits' : 'items wait'} for you{more.some((n) => n.overdue) ? <span className="text-danger">, {more.filter((n) => n.overdue).length} overdue</span> : null}</span>}>
          <div className="-mx-4 sm:-mx-5"><SettledList>
            {more.map((n, i) => (
              <RowLink key={`${n.type}-${n.id}-${n.action}-${more.slice(0, i).filter((x) => x.id === n.id && x.action === n.action).length}`} href={subjectHref(n.type, n.id)!} emphasis refText={n.ref} title={n.title}
                meta={<><span className="font-semibold text-ink">{n.action}</span>{n.detail ? <span>{n.detail}</span> : null}</>} right={<>{n.overdue ? <Badge tone="danger">Overdue</Badge> : null}<Due n={n} /></>} />
            ))}
          </SettledList></div>
        </Expandable></Section>
      ) : null}
    </>
  );
}
