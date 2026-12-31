import type { Metadata } from 'next';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { dayInCompanyTz, fmtDate } from '@/lib/format';
import { read } from '@/lib/core/queries';
import type { ProductsHome } from '@/lib/growth/types';
import { CustomerButton, IncidentRow, ProductButton, ReleaseRow } from '@/components/growth/products';
import { LINK } from '@/components/engineering/shared';
import { List } from '@/components/stock/shared';
import { NextStep, PageHeader, RowLink, Section, StateBadge, StatTiles, Tabs } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Software products' };

export default async function ProductsPage({ searchParams }: { searchParams: Promise<{ view?: string }> }) {
  const [sp, d] = await Promise.all([searchParams, read<ProductsHome | null>('products_home')]);
  if (!d) notFound();
  const view = sp.view === 'customers' ? 'customers' : 'products', open = d.incidents.filter((i) => i.state !== 'closed'), major = open.filter((i) => i.major && i.state === 'open')[0], stuck = d.releases.find((r) => ['paused', 'reassess'].includes(r.state) || r.figures.blocking > 0), soon = dayInCompanyTz(new Date(Date.now() + 30 * 864e5));
  const ending = d.customers.filter((c) => c.state === 'active' && c.ends_on && c.ends_on <= soon), asks = d.customers.filter((c) => c.open > 0);
  return (
    <>
      <PageHeader title="Software products" kicker="Growth" actions={view === 'customers' ? (d.can.customer ? <CustomerButton documents={d.documents} people={d.people} /> : null) : d.can.product ? <ProductButton /> : null} />
      {major ? <NextStep text={`Major incident: ${major.title}.`} holder={major.owner}><Link className={LINK} href={`/products/incidents/${major.id}`}>Open the incident</Link></NextStep>
        : stuck ? <NextStep text={`${stuck.product} ${stuck.version} needs attention before more people get it.`}><Link className={LINK} href={`/products/releases/${stuck.id}`}>Open the release</Link></NextStep>
        : asks.length ? <NextStep text={`${asks[0].name} waits for an answer.`} holder={asks[0].owner}><Link className={LINK} href={`/products/customers/${asks[0].id}`}>Open the customer</Link></NextStep>
        : <NextStep idle text="No product or customer waits." />}
      <StatTiles items={[{ label: 'Products', value: d.products.filter((p) => p.stage !== 'retired').length }, { label: 'Open incidents', value: open.length, tone: open.length ? 'danger' : undefined, href: open.length ? '/products#incidents' : undefined }, { label: 'Customers', value: d.customers.filter((c) => c.state !== 'closed').length, href: '/products?view=customers' }, { label: 'Agreements that end in 30 days', value: ending.length, tone: ending.length ? 'warn' : undefined, href: '/products?view=customers' }]} />
      <Tabs current={view} tabs={[{ key: 'products', label: 'Products', href: '/products' }, { key: 'customers', label: 'Customers', href: '/products?view=customers', count: asks.length || undefined }]} />
      {view === 'customers' ? (
        <Section title="Customers" count={d.customers.length}><List rows={d.customers} keep={30} empty="No customer is assigned to you. You see only the customers you work with.">{(c) => <RowLink key={c.id} href={`/products/customers/${c.id}`} refText={c.ref} title={c.name} emphasis={c.open > 0} meta={<><span>With {c.owner}</span>{c.ends_on ? <span className={ending.includes(c) ? 'num font-semibold text-warn' : 'num'}>Ends {fmtDate(c.ends_on)}</span> : null}{c.open ? <span className="font-semibold text-danger">{c.open} open {c.open === 1 ? 'case' : 'cases'}</span> : null}</>} right={<StateBadge kind="cu_customer" state={c.state} />} />}</List></Section>
      ) : <>
        <Section title="Products" count={d.products.length} className="mb-5"><List rows={d.products} empty="No product is registered.">{(p) => <RowLink key={p.id} href={`/products/${p.id}`} refText={p.ref} title={p.name} emphasis={p.major > 0} meta={<><span>Lead: {p.lead_name}</span><span className="num">{p.build ? `Latest build ${p.build}` : 'No build yet'}</span>{p.incidents ? <span className="font-semibold text-danger">{p.incidents} open {p.incidents === 1 ? 'incident' : 'incidents'}</span> : null}</>} right={<StateBadge kind="sw_product" state={p.stage} />} />}</List></Section>
        {d.incidents.length ? <Section id="incidents" title="Incidents" count={open.length} className="mb-5"><List rows={d.incidents} keep={8} first={(i) => i.state !== 'closed'} empty="No incident.">{(i) => <IncidentRow key={i.id} i={i} />}</List></Section> : null}
        <Section title="Releases" count={d.releases.length}><List rows={d.releases} keep={10} empty="No release is prepared.">{(r) => <ReleaseRow key={r.id} r={r} />}</List></Section>
      </>}
    </>
  );
}
