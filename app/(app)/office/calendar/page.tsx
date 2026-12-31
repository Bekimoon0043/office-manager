import Link from 'next/link';
import { fmtDate, fmtDateTime, fmtDay, todayInCompanyTz } from '@/lib/format';
import { ENTRY_KINDS, type Entry } from '@/lib/office';
import { subjectHref } from '@/lib/labels';
import { read } from '@/lib/core/queries';
import { Empty, PageHeader, RowLink, Section } from '@/components/ui/display';
import { Button } from '@/components/ui/button';

export const metadata = { title: 'Calendar' };
const plus = (d: string, n: number) => new Date(Date.parse(`${d}T00:00:00Z`) + n * 86400000).toISOString().slice(0, 10);

export default async function CalendarPage({ searchParams }: { searchParams: Promise<{ from?: string }> }) {
  const sp = await searchParams, today = todayInCompanyTz();
  const day = /^\d{4}-\d{2}-\d{2}$/.test(sp.from ?? '') && !Number.isNaN(Date.parse(sp.from!)) ? sp.from! : today;
  const from = plus(day, -((new Date(`${day}T00:00:00Z`).getUTCDay() + 6) % 7)), to = plus(from, 13);
  const rows = await read<Entry[]>('office_calendar', { p_from: from, p_to: to });
  const days = Array.from({ length: 14 }, (_, i) => plus(from, i));
  const link = (d: string, label: string) => <Button asChild variant="secondary"><Link href={`/office/calendar?from=${d}`}>{label}</Link></Button>;
  return (
    <>
      <PageHeader back={{ href: '/office', label: 'People and office' }} title={`${fmtDate(from)} to ${fmtDate(to)}`} actions={<>{link(plus(from, -14), 'Earlier')}{link(today, 'Today')}{link(plus(from, 14), 'Later')}</>} />
      {days.map((d) => { const list = rows.filter((r) => r.day === d); return (
        <Section key={d} title={<span className={d === today ? 'text-brand' : ''}>{fmtDay(d)}{d === today ? ', today' : ''}</span>} className="mb-3">{list.length ? list.map((r, i) => (
          <RowLink key={i} href={r.type && r.id ? subjectHref(r.type, r.id) : null} refText={ENTRY_KINDS[r.kind]} title={r.title} meta={r.note ? <span>{r.note}</span> : null} right={<span className="num text-muted">{r.at ? fmtDateTime(r.at).split(', ').pop() : r.last_day && r.last_day !== r.day ? `until ${fmtDate(r.last_day)}` : null}</span>} />)) : <Empty>Nothing planned.</Empty>}</Section>); })}
    </>
  );
}
