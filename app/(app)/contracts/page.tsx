import type { Metadata } from 'next';
import Link from 'next/link';
import { read } from '@/lib/session';
import type { ContractsOverview } from '@/lib/contracts';
import { WaitingEvents } from '@/components/contracts/capture';
import { CertRow, ClockRow, ContractRow, EventRow, NoticeRow, OfferRow, PermitRow, SecurityItem, PositionMeters } from '@/components/contracts/shared';
import { MoneyFigures, money } from '@/components/buying/shared';
import { List, Waiting, Queue } from '@/components/stock/shared';
import { Button } from '@/components/ui/button';
import { Empty, PageHeader, Section, Tabs } from '@/components/ui/display';
import { StateChart } from '@/components/graphs/state-chart';
import { Yours } from '@/components/buying/yours';

export const metadata: Metadata = { title: 'Contracts' };
const VIEWS = [['now', 'Now'], ['events', 'Instructions and delays'], ['contracts', 'Contracts'], ['money', 'Client payments']] as const;

export default async function ContractsPage({ searchParams }: { searchParams: Promise<{ view?: string }> }) {
  const sp = await searchParams;
  const view = VIEWS.find(([k]) => k === sp.view)?.[0] ?? 'now';
  const o = await read<ContractsOverview | null>('contracts_overview', { p_view: view });
  const tabs = VIEWS.map(([key, label]) => ({ key, label, href: key === 'now' ? '/contracts' : `/contracts?view=${key}` }));
  if (!o) return null;
  const quiet = view === 'now' && ![o.clocks, o.events, o.notices, o.offers, o.permits, o.certs, o.securities].some((x) => x?.length);
  return (
    <>
      <PageHeader title="Contracts" actions={<Button asChild variant="primary"><Link href="/contracts/new">Record an instruction or delay</Link></Button>} />
      <WaitingEvents me={o.me.id} />
      <Tabs current={view} tabs={tabs} />
      {view === 'now' ? <Yours types={['com_']} /> : null}
      {quiet ? <Section><Empty>Nothing is waiting. If somebody asks for a change or stops the work, record it the same day.</Empty></Section> : null}
      {view === 'now' ? <>
        <Waiting items={[['clocks', 'Deadlines', o.clocks], ['events', 'To review', o.events], ['notices', 'Notices', o.notices], ['offers', 'With the client', o.offers], ['permits', 'Changed work that may proceed', o.permits], ['certs', 'Client payments', o.certs], ['securities', 'Guarantees, retention and duties', o.securities]]} />
        <Queue id="clocks" title="Deadlines" rows={o.clocks}>{(k) => <ClockRow key={k.id} k={k} />}</Queue>
        <Queue id="events" title="To review" rows={o.events}>{(e) => <EventRow key={e.id} e={e} />}</Queue>
        <Queue id="notices" title="Notices" rows={o.notices}>{(n) => <NoticeRow key={n.id} n={n} />}</Queue>
        <Queue id="offers" title="With the client" rows={o.offers}>{(f) => <OfferRow key={f.id} f={f} />}</Queue>
        <Queue id="permits" title="Changed work that may proceed" rows={o.permits}>{(t) => <PermitRow key={t.id} t={t} />}</Queue>
        <Queue id="certs" title="Client payments" rows={o.certs}>{(t) => <CertRow key={t.id} t={t} />}</Queue>
        <Queue id="securities" title="Guarantees, retention and duties" rows={o.securities}>{(s) => <SecurityItem key={s.id} s={s} me={o.me} can={false} project="" showContract />}</Queue>
      </> : null}
      {view === 'events' && (o.events?.length ?? 0) > 1 ? <StateChart title="Instructions and delays by step" kind="com_event" unit={['record', 'records']} states={o.events!.map((e) => e.state)} /> : null}
      {view === 'events' ? <Section title="Instructions and delays" count={o.events?.length}><List rows={o.events} empty="Nothing is recorded yet.">{(e) => <EventRow key={e.id} e={e} />}</List></Section> : null}
      {view === 'contracts' ? <Section title="Contracts" count={o.contracts?.length}><List rows={o.contracts} empty="No contract is recorded that you can open. The project owner adds it on the project's contracts page.">{(c) => <ContractRow key={c.id} c={c} />}</List></Section> : null}
      {view === 'money' ? <>
        {o.contracts?.map((c) => c.position ? <Section key={c.id} title={<Link className="hover:underline" href={`/contracts/${c.id}`}>{c.project}: {c.title}</Link>} className="mb-5"><PositionMeters p={c.position} /><MoneyFigures items={[['contract today', money(c.position.current, c.position.currency)], ['work certified', money(c.position.certified, c.position.currency)], ['received, with the advance', money(c.position.received, c.position.currency)], ['certified, not paid', money(c.position.unpaid, c.position.currency), Number(c.position.unpaid) > 0], ['retention withheld', money(c.position.retention_open, c.position.currency)]]} /></Section> : null)}
        <Section title="Applications and certificates" count={o.certs?.length} className="mb-5"><List rows={o.certs} empty="No payment application that you can see.">{(t) => <CertRow key={t.id} t={t} />}</List></Section>
        {o.securities?.length ? <Section title="Guarantees, retention and duties" count={o.securities.length}>{o.securities.map((s) => <SecurityItem key={s.id} s={s} me={o.me} can={false} project="" showContract />)}</Section> : null}
      </> : null}
    </>
  );
}
