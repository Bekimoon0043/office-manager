import Link from 'next/link';
import type { Claim, Row } from '@/lib/assist';
import { fmtDateTime } from '@/lib/format';
import { subjectHref } from '@/lib/labels';
import { LINK } from '@/components/engineering/shared';
import { Badge, RowLink, StateBadge } from '@/components/ui/display';

export function DeskRow({ x }: { x: Row }) {
  return <RowLink href={subjectHref(x.type, x.id)} emphasis={x.mine} refText={`${x.ref}${x.kind ? ` · ${x.kind}` : ''}${x.project ? ` · ${x.project}` : ''}`} title={x.title ?? 'File'}
    meta={<>{x.why && ['review', 'returned', 'received', 'verified'].includes(x.state) ? <span className="text-ink">{x.why}</span> : null}{x.open ? <span className="num">{x.open} {x.open === 1 ? 'detail' : 'details'} to check</span> : null}{x.result ? <span className="num">Filed as {x.result}</span> : null}{x.holder && !x.mine && !['filed', 'same', 'withdrawn', 'applied', 'superseded'].includes(x.state) ? <span>With {x.holder}</span> : null}</>}
    right={<>{x.urgent && x.state !== 'applied' ? <Badge tone="danger">Read today</Badge> : null}<StateBadge kind={x.type} state={x.state} />{x.due_at && !['filed', 'same', 'withdrawn', 'applied'].includes(x.state) ? <span className={x.late ? 'num font-semibold text-danger' : 'num text-muted'}>{x.late ? 'Late, was due ' : 'Due '}{fmtDateTime(x.due_at)}</span> : null}</>} />;
}

const KIND: Record<Claim['kind'], { label: string; tone: 'ok' | 'warn' | 'info' | 'neutral' }> = {
  verified: { label: 'On record', tone: 'ok' }, observation: { label: 'Not confirmed', tone: 'warn' }, proposal: { label: 'What you can do', tone: 'info' }, missing: { label: 'Not known', tone: 'neutral' },
};
export function claimHref(c: Claim): string | null {
  switch (c.type) {
    case 'routing': return '/routing';
    case 'project_stock': return c.id ? `/projects/${c.id}/stock` : null;
    case 'project_quality': return c.id ? `/projects/${c.id}/engineering` : null;
    case 'project_purchasing': return c.id ? `/projects/${c.id}/purchasing` : null;
    default: return subjectHref(c.type, c.id);
  }
}
export function ClaimRow({ c, choose }: { c: Claim; choose?: boolean }) {
  const href = claimHref(c), k = choose && c.kind === 'missing' ? { label: 'Choose first', tone: 'warn' as const } : KIND[c.kind];
  return (
    <div className="flex flex-col gap-1 border-b border-rule px-4 py-3 sm:flex-row sm:items-start sm:gap-4">
      <span className="shrink-0 sm:w-32"><Badge tone={k.tone}>{k.label}</Badge></span>
      <p className="min-w-0 flex-1 break-words">{c.text}{href ? <> <Link className={`${LINK} whitespace-nowrap`} href={href}>{c.ref ?? 'Open'}</Link></> : c.ref ? <span className="num text-muted"> {c.ref}</span> : null}</p>
    </div>
  );
}
