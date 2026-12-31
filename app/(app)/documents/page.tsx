import Link from 'next/link';
import type { Metadata } from 'next';
import { loadDocumentsList } from '@/lib/core/workspaces';
import { fmtDate } from '@/lib/format';
import { Badge, Empty, PageHeader, RowLink, Section, Tabs, NextStep } from '@/components/ui/display';
import { Button } from '@/components/ui/button';
import { Input, Select } from '@/components/ui/form';
import { Bars, ChartCard } from '@/components/graphs/parts';
import { tally } from '@/components/graphs/split';
import { LinkPending } from '@/components/link-pending';

export const metadata: Metadata = { title: 'Documents' };

const FOLD = 40;

export default async function DocumentsPage({ searchParams }: { searchParams: Promise<{ q?: string; view?: string; class?: string; all?: string }> }) {
  const sp = await searchParams;
  const { view, q, loaded, rows, ackRows, classes, chosen, unfinished, projectRef } = await loadDocumentsList(sp);
  const short = (code: string) => code.replace('FILE.', '');
  const href = (v: string, c?: string | null, all?: boolean) => `/documents?view=${v}${q ? `&q=${encodeURIComponent(q)}` : ''}${c ? `&class=${encodeURIComponent(c)}` : ''}${all ? '&all=1' : ''}`;
  const kinds = tally(loaded.map((r) => `${short(r.filing_class_code)} ${r.filing_classes?.label ?? ''}`), 5).map((x) => ({ ...x, href: href(view, x.label.split(' ')[0]) }));
  const shown = sp.all === '1' || rows.length <= FOLD + 5 ? rows : rows.slice(0, FOLD);

  return (
    <>
      <div>
        <PageHeader title="Documents" actions={<Button asChild variant="primary"><Link href="/documents/new">Add record</Link></Button>} />
        <form className="mb-3 flex flex-wrap gap-2" action="/documents" method="get" role="search">
          <input type="hidden" name="view" value={view} />
          <label htmlFor="q" className="sr-only">Search by title or reference</label>
          <Input id="q" name="q" defaultValue={q} placeholder="Title or reference" className="min-w-0 max-w-md flex-1 basis-56" />
          {classes.length > 1 ? <>
            <label htmlFor="class" className="sr-only">Filed under</label>
            <Select id="class" name="class" defaultValue={chosen ?? ''} className="min-w-0 max-w-sm flex-1 basis-56">
              <option value="">All classes</option>
              {classes.map(([c, label]) => <option key={c} value={c}>{c} {label}</option>)}
            </Select>
          </> : null}
          <Button type="submit" variant="secondary">Search</Button>
        </form>
      </div>
      <Tabs current={view} tabs={[
        { key: 'all', label: 'All', href: href('all') },
        { key: 'ack', label: 'To acknowledge', href: href('ack'), count: ackRows.length },
        { key: 'mine', label: 'Mine', href: href('mine') },
        { key: 'archived', label: 'Archived', href: href('archived') },
      ]} />
      {ackRows.length && view === 'all' && !q ? (
        <NextStep mine label="Look here first" text={ackRows.length === 1 ? 'Read and acknowledge the document issued to you.' : `Read and acknowledge the ${ackRows.length} documents issued to you.`}><Button asChild variant="primary"><Link href={href('ack')}>Open {ackRows.length === 1 ? 'it' : 'the list'}</Link></Button></NextStep>
      ) : unfinished ? (
        <NextStep mine label="Look here first" text={<>Your record has no approved revision yet: {unfinished.title}</>}><Button asChild variant="primary"><Link href={`/documents/${unfinished.id}`} className="relative">Open {unfinished.ref}<LinkPending /></Link></Button></NextStep>
      ) : null}
      {view === 'all' && !q && !chosen && kinds.length > 1 ? <ChartCard title="What was filed" note={loaded.length < 150 ? 'Records by class' : 'The latest 150 records by class'} className="mb-5"><Bars unit={['record', 'records']} items={kinds} /></ChartCard> : null}
      <Section title={view === 'ack' ? 'Issued to you, not yet acknowledged' : 'Records'} count={rows.length}>
        {rows.length === 0 ? (
          <Empty>{q ? 'No record you can read matches that search.' : view === 'ack' ? 'Nothing is waiting for your acknowledgment.' : 'No records you can read here yet.'}</Empty>
        ) : shown.map((d) => (
          <RowLink
            key={d.id} href={`/documents/${d.id}`}
            refText={`${d.ref}${d.project_id ? ` · ${projectRef.get(d.project_id) ?? 'project'}` : ' · company'}`}
            meta={`${short(d.filing_class_code)} ${d.filing_classes?.label ?? ''}`}
            title={d.title}
            right={
              <>
                {d.current_revision_id ? null : <Badge tone="warn">Not yet approved</Badge>}
                {d.access_class !== 'TEAM' ? <Badge tone="gold">{d.access_class === 'COST' ? 'Cost' : 'Limited'}</Badge> : null}
                <span className="num text-muted">{fmtDate(d.created_at)}</span>
              </>
            }
          />
        ))}
        {shown.length < rows.length ? <p className="px-4 py-2"><Link className="tap inline-flex min-h-11 items-center text-sm font-semibold text-brand hover:underline" href={href(view, chosen, true)} scroll={false}>Show all {rows.length}</Link></p> : null}
      </Section>
    </>
  );
}
