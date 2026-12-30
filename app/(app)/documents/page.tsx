import Link from 'next/link';
import type { Metadata } from 'next';
import { getMe } from '@/lib/session';
import { createClient } from '@/lib/supabase/server';
import { fmtDate } from '@/lib/format';
import { Badge, Empty, PageHeader, RowLink, Section, Tabs, NextStep } from '@/components/ui/display';
import { Button } from '@/components/ui/button';
import { Input, Select } from '@/components/ui/form';
import { Bars, ChartCard } from '@/components/graphs/parts';
import { tally } from '@/components/graphs/split';
import { LinkPending } from '@/components/link-pending';

export const metadata: Metadata = { title: 'Documents' };

type Row = {
  id: string; ref: string; title: string; filing_class_code: string; access_class: string; status: string; project_id: string | null;
  current_revision_id: string | null; created_at: string; owner_id: string; filing_classes: { label: string } | null;
};

const FOLD = 40;

export default async function DocumentsPage({ searchParams }: { searchParams: Promise<{ q?: string; view?: string; class?: string; all?: string }> }) {
  const sp = await searchParams;
  const me = await getMe();
  const view = sp.view === 'mine' || sp.view === 'ack' || sp.view === 'archived' ? sp.view : 'all';
  const q = (sp.q ?? '').trim().slice(0, 80);
  const supabase = await createClient();

  // issues waiting for this person's acknowledgment
  const { data: pendingAck } = await supabase
    .from('document_issue_recipients')
    .select('id, issue_id, document_issues!inner(document_id, ref, purpose, status)')
    .eq('person_id', me.person.id).is('acknowledged_at', null).eq('ack_required', true).limit(100);
  const ackRows = (pendingAck ?? []).map((r) => {
    const issue = (Array.isArray(r.document_issues) ? r.document_issues[0] : r.document_issues) as { document_id: string; ref: string; purpose: string; status: string };
    return { recipientId: r.id as string, ...issue };
  }).filter((r) => r.status === 'current');

  let query = supabase
    .from('documents')
    .select('id, ref, title, filing_class_code, access_class, status, project_id, current_revision_id, created_at, owner_id, filing_classes(label)')
    .order('created_at', { ascending: false })
    .limit(150);
  query = view === 'archived' ? query.eq('status', 'archived') : query.eq('status', 'active');
  if (view === 'mine') query = query.eq('owner_id', me.person.id);
  if (view === 'ack') query = query.in('id', ackRows.length ? ackRows.map((r) => r.document_id) : ['00000000-0000-0000-0000-000000000000']);
  if (q) {
    const safe = q.replace(/[%,()]/g, ' ');
    query = query.or(`title.ilike.%${safe}%,ref.ilike.%${safe}%`);
  }
  const { data, error } = await query;
  if (error) throw new Error(error.message);
  const loaded = (data ?? []) as unknown as Row[];
  const short = (code: string) => code.replace('FILE.', '');
  // the classes of the records already loaded; no second question to the database
  const classes = [...new Map(loaded.map((r) => [short(r.filing_class_code), r.filing_classes?.label ?? ''])).entries()].sort(([a], [b]) => a.localeCompare(b, 'en', { numeric: true }));
  const chosen = classes.some(([c]) => c === sp.class) ? sp.class! : null;
  const rows = chosen ? loaded.filter((r) => short(r.filing_class_code) === chosen) : loaded;
  // the reader's own record that has waited longest for an approved revision
  const unfinished = view === 'all' && !q && !chosen ? loaded.filter((r) => r.owner_id === me.person.id && !r.current_revision_id).at(-1) : undefined;
  const href = (v: string, c?: string | null, all?: boolean) => `/documents?view=${v}${q ? `&q=${encodeURIComponent(q)}` : ''}${c ? `&class=${encodeURIComponent(c)}` : ''}${all ? '&all=1' : ''}`;
  const kinds = tally(loaded.map((r) => `${short(r.filing_class_code)} ${r.filing_classes?.label ?? ''}`), 5).map((x) => ({ ...x, href: href(view, x.label.split(' ')[0]) }));
  const shown = sp.all === '1' || rows.length <= FOLD + 5 ? rows : rows.slice(0, FOLD);
  const projectIds = [...new Set(rows.map((r) => r.project_id).filter(Boolean))] as string[];
  const { data: projects } = projectIds.length ? await supabase.from('projects').select('id, ref').in('id', projectIds) : { data: [] };
  const projectRef = new Map((projects ?? []).map((p) => [p.id as string, p.ref as string]));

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
