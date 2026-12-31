import type { ReactNode } from 'react';
import type { Metadata } from 'next';
import { CalendarClock, FileText, FolderKanban, HandCoins, ListTodo, PencilRuler, Rocket, ScanText, Search, Sprout, ShoppingCart, UserRound, Users, Warehouse, type LucideIcon } from 'lucide-react';
import { read } from '@/lib/core/queries';
import { fmtDate } from '@/lib/format';
import { subjectHref } from '@/lib/labels';
import { Empty, PageHeader, Row, RowLink, Section, StateBadge } from '@/components/ui/display';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/form';

export const metadata: Metadata = { title: 'Search' };

type Results = {
  projects: Array<{ id: string; ref: string | null; name: string; stage: string }>;
  tasks: Array<{ id: string; ref: string; title: string; state: string }>;
  documents: Array<{ id: string; ref: string; title: string; class: string }>;
  renewals: Array<{ id: string; ref: string; title: string; issuing_office: string; deadline: string | null }>;
  engineering: Array<{ type: string; id: string; ref: string; title: string; state: string }>;
  stock: Array<{ type: string; id: string; ref: string; title: string; state: string }>;
  buying: Array<{ type: string; id: string; ref: string; title: string; state: string }>;
  contracts: Array<{ type: string; id: string; ref: string; title: string; state: string | null }>;
  office: Array<{ type: string; id: string; ref: string; title: string; state: string }>;
  rollout: Array<{ type: 'ro_release' | 'ro_defect' | 'ro_load'; id: string; ref: string; title: string | null; state: string }>;
  growth: Array<{ type: keyof typeof GROWTH_KIND; id: string; ref: string; title: string; state: string }>;
  assist: Array<{ type: 'ai_intake' | 'ai_job'; id: string; ref: string; title: string | null; state: string }>;
  people: Array<{ id: string; name: string; job_title: string | null }>;
};

const SEARCH_KIND = { defect: 'defect', inspection: 'inspection', submittal: 'submittal', lot: 'lot', work_front: 'position', rfi: 'rfi', requirement: 'requirement' } as Record<string, 'defect' | 'inspection' | 'submittal' | 'lot' | 'position' | 'rfi' | 'requirement'>;

const STOCK_KIND = { stock_item: 'stock_item', stock_batch: 'stock_status', stock_place: 'stock_item', stock_supply: 'stock_record', stock_demand: 'stock_record', stock_issue: 'stock_issue', stock_transfer: 'stock_transfer', stock_service: 'stock_service', stock_case: 'stock_record', stock_count: 'stock_record' } as Record<string, 'stock_item' | 'stock_status' | 'stock_record' | 'stock_issue' | 'stock_transfer' | 'stock_service'>;

const BUY_KIND = { buy_request: 'buy_need', buy_round: 'buy_round', buy_order: 'buy_order', buy_shipment: 'buy_shipment', buy_supplier: 'buy_check', buy_payment: 'buy_payment', buy_case: 'buy_case' } as Record<string, 'buy_need' | 'buy_round' | 'buy_order' | 'buy_shipment' | 'buy_check' | 'buy_payment' | 'buy_case'>;

const CONTRACT_KIND = { com_contract: 'com_contract', com_event: 'com_event', com_notice: 'com_notice', com_offer: 'com_offer', com_cert: 'com_cert' } as Record<string, 'com_contract' | 'com_event' | 'com_notice' | 'com_offer' | 'com_cert'>;

const GROWTH_KIND = { ws_order: 'ws_order', ws_definition: 'ws_definition', sw_product: 'sw_product', cu_incident: 'cu_incident', cu_customer: 'cu_customer', ev_event: 'ev_event', bd_listing: 'bd_listing', es_unit: 'es_build', sp_zone: 'sp_zone' } as const;

/** The searched words inside a result, marked. */
function Hit({ text, q }: { text: string; q: string }) {
  const at = text.toLowerCase().indexOf(q.toLowerCase());
  if (at < 0) return text;
  return <>{text.slice(0, at)}<mark className="rounded-[3px] bg-gold-soft text-gold-ink">{text.slice(at, at + q.length)}</mark>{text.slice(at + q.length)}</>;
}

export default async function SearchPage({ searchParams }: { searchParams: Promise<{ q?: string }> }) {
  const sp = await searchParams;
  const q = (sp.q ?? '').trim().slice(0, 80);
  const r = q.length >= 2 ? await read<Results>('search', { p_q: q }) : null;
  const hit = (s: string | null | undefined) => <Hit text={s ?? ''} q={q} />;
  const groups: Array<{ key: string; title: string; icon: LucideIcon; rows: ReactNode[] }> = !r ? [] : [
    { key: 'projects', title: 'Projects', icon: FolderKanban, rows: r.projects.map((p) => <RowLink key={p.id} href={`/projects/${p.id}`} refText={p.ref} title={hit(p.name)} right={<StateBadge kind="project" state={p.stage} />} />) },
    { key: 'work', title: 'Work', icon: ListTodo, rows: r.tasks.map((t) => <RowLink key={t.id} href={`/tasks/${t.id}`} refText={t.ref} title={hit(t.title)} right={<StateBadge kind="task" state={t.state} />} />) },
    { key: 'documents', title: 'Documents', icon: FileText, rows: r.documents.map((d) => <RowLink key={d.id} href={`/documents/${d.id}`} refText={`${d.ref} · ${d.class.replace('FILE.', '')}`} title={hit(d.title)} />) },
    { key: 'renewals', title: 'Renewals', icon: CalendarClock, rows: r.renewals.map((x) => <RowLink key={x.id} href={`/renewals/${x.id}`} refText={x.ref} title={hit(x.title)} meta={<span>{x.issuing_office}</span>} right={x.deadline ? <span className="num text-muted">{fmtDate(x.deadline)}</span> : null} />) },
    { key: 'engineering', title: 'Technical and quality', icon: PencilRuler, rows: r.engineering.map((x, i) => <RowLink key={`${x.id}-${i}`} href={subjectHref(x.type, x.id) ?? '/quality'} refText={x.ref} title={hit(x.title)} right={<StateBadge kind={SEARCH_KIND[x.type]} state={x.state} />} />) },
    { key: 'stock', title: 'Stock and assets', icon: Warehouse, rows: r.stock.map((x) => <RowLink key={`${x.type}${x.id}`} href={subjectHref(x.type, x.id) ?? '/stock'} refText={x.ref} title={hit(x.title)} right={<StateBadge kind={STOCK_KIND[x.type]} state={x.state} />} />) },
    { key: 'buying', title: 'Purchasing', icon: ShoppingCart, rows: r.buying.map((x, i) => <RowLink key={`${x.id}-${i}`} href={subjectHref(x.type, x.id) ?? '/purchasing'} refText={x.ref} title={hit(x.title)} right={<StateBadge kind={BUY_KIND[x.type]} state={x.state} />} />) },
    { key: 'contracts', title: 'Contracts', icon: HandCoins, rows: r.contracts.map((x) => <RowLink key={`${x.type}${x.id}`} href={subjectHref(x.type, x.id) ?? '/contracts'} refText={x.ref} title={hit(x.title)} right={x.state ? <StateBadge kind={CONTRACT_KIND[x.type] ?? 'com_check'} state={x.state} /> : null} />) },
    { key: 'office', title: 'Office', icon: Users, rows: r.office.map((x) => <RowLink key={x.id} href={`/office/cases/${x.id}`} refText={x.ref} title={hit(x.title)} right={<StateBadge kind="office" state={x.state} />} />) },
    { key: 'rollout', title: 'Rollout', icon: Rocket, rows: r.rollout.map((x) => <RowLink key={x.id} href={subjectHref(x.type, x.id)} refText={x.ref} title={hit(x.title ?? x.ref)} right={<StateBadge kind={x.type} state={x.state} />} />) },
    { key: 'growth', title: 'Growth', icon: Sprout, rows: r.growth.map((x) => <RowLink key={x.id} href={subjectHref(x.type, x.id)} refText={x.ref} title={hit(x.title)} right={<StateBadge kind={GROWTH_KIND[x.type]} state={x.state} />} />) },
    { key: 'assist', title: 'Received files and checks', icon: ScanText, rows: r.assist.map((x) => <RowLink key={x.id} href={subjectHref(x.type, x.id)} refText={x.ref} title={hit(x.title ?? x.ref)} right={<StateBadge kind={x.type} state={x.state} />} />) },
    { key: 'people', title: 'People', icon: UserRound, rows: r.people.map((p) => <Row key={p.id}><span className="font-semibold">{hit(p.name)}</span>{p.job_title ? <span className="text-muted"> · {p.job_title}</span> : null}</Row>) },
  ].filter((g) => g.rows.length);
  const total = groups.reduce((n, g) => n + g.rows.length, 0);
  return (
    <>
      <PageHeader title="Search" />
      <form className="mb-5 flex max-w-3xl gap-2" action="/search" method="get" role="search">
        <label htmlFor="q" className="sr-only">Search projects, work, documents and people</label>
        <div className="relative min-w-0 flex-1">
          <Search aria-hidden="true" className="pointer-events-none absolute top-1/2 left-3.5 size-5 -translate-y-1/2 text-muted" />
          <Input id="q" name="q" type="search" defaultValue={q} placeholder="Reference, title, client or name" autoFocus={!q} className="min-h-12 pl-11 text-base" />
        </div>
        <Button type="submit" variant="primary" className="min-h-12">Search</Button>
      </form>
      {!r ? (
        <Section><Empty>Enter at least two characters. Only records you are allowed to open are searched.</Empty></Section>
      ) : total === 0 ? (
        <Section><Empty>Nothing you can open matches “{q}”.</Empty></Section>
      ) : (
        <>
          <div className="mb-5 flex flex-wrap items-center gap-2">
            <p role="status" className="mr-2 text-sm text-muted"><span className="num font-semibold text-ink">{total}</span> {total === 1 ? 'result' : 'results'} for “{q}”</p>
            {groups.length > 1 ? groups.map((g) => (
              <a key={g.key} href={`#${g.key}`} className="tap max-sm:hidden inline-flex min-h-11 items-center gap-2 rounded-full bg-paper px-4 text-sm font-medium shadow-card transition-[box-shadow,scale] duration-150 hover:shadow-raised active:scale-[.97]">
                <g.icon className="size-4 text-brand" aria-hidden="true" />{g.title}<span className="num text-muted">{g.rows.length}</span>
              </a>
            )) : null}
          </div>
          <div className="gap-5 xl:columns-2">
            {groups.map((g) => (
              <Section key={g.key} id={g.key} className="mb-5 scroll-mt-20 break-inside-avoid" count={g.rows.length} title={<><g.icon className="size-4.5 text-brand" aria-hidden="true" />{g.title}</>}>{g.rows}</Section>
            ))}
          </div>
        </>
      )}
    </>
  );
}
