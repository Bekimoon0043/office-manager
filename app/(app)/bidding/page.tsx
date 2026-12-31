import type { Metadata } from 'next';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fmtDateTime } from '@/lib/format';
import { read } from '@/lib/core/queries';
import type { BiddingHome } from '@/lib/growth/types';
import { DIRECTION, ListingButton, RuleFacts } from '@/components/growth/bidding';
import { Buttons, Do, RequestLink, many } from '@/components/growth/shared';
import { check } from '@/components/contracts/shared';
import { LINK, note, pick, text } from '@/components/engineering/shared';
import { List, number } from '@/components/stock/shared';
import { Badge, NextStep, PageHeader, Row, RowLink, Section, StateBadge, StatTiles, Tabs } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Bidding' };

export default async function BiddingPage({ searchParams }: { searchParams: Promise<{ view?: string }> }) {
  const [sp, d] = await Promise.all([searchParams, read<BiddingHome | null>('bidding_home')]);
  if (!d) notFound();
  const views = [['lots', 'Lots', 0], ['accounts', 'Accounts', d.accounts.filter((a) => a.can_check && a.state === 'checking').length], ['rules', 'Rules', 0]] as const, view = views.find(([k]) => k === sp.view)?.[0] ?? 'lots';
  const active = d.listings.filter((l) => ['draft', 'published', 'closed'].includes(l.state)), now = Date.now(), due = active.find((l) => l.state === 'published' && new Date(l.closes_at).getTime() <= now), judge = active.find((l) => l.state === 'closed'), checkMe = d.accounts.find((a) => a.can_check && a.state === 'checking'), good = d.rules.filter((r) => r.state === 'approved');
  return (
    <>
      <PageHeader title="Bidding" kicker="Growth" actions={!d.can ? null : view === 'accounts' ? <Do op="bidding.account" variant="primary" label="Add an account" title="Add an account" description="Another person checks who stands behind it." fields={[text('name', 'Name', '', { required: true }), text('contact', 'Contact', '', { required: true }), check('is_company', 'This account is Luxurycon itself'), many('people', 'Our people who take part through it', d.people, { help: 'They cannot prepare, review or decide its lots.' })]} />
        : view === 'rules' ? <Do op="bidding.rules" kit="rules" variant="primary" label="Propose rules" title="Propose bidding rules" description="Management decides. Published rules never change; a new version applies to new lots." fields={[text('name', 'Name', '', { required: true, help: 'The same name makes a new version.' }), pick('direction', 'Which offer leads', [{ value: 'highest', label: DIRECTION.highest }, { value: 'lowest', label: DIRECTION.lowest }], { required: true }), pick('tie_rule', 'When two offers are equal', [{ value: 'earliest', label: 'The earlier one leads' }, { value: 'review', label: 'The reviewer decides' }], { required: true }), pick('second_rule', 'Two offers in the same second', [{ value: 'receipt', label: 'The order of receipt decides' }, { value: 'review', label: 'The reviewer decides' }], { required: true }), pick('withdrawal', 'Withdrawing an offer', [{ value: 'until_close', label: 'Until the end' }, { value: 'never', label: 'Never' }], { required: true }), number('extend_minutes', 'Extra minutes after a late offer', 0, { help: '0 means that the end never moves.' }), note('Fees', true, 'fees'), note('Disputes', true, 'disputes')]} />
        : good.length ? <ListingButton d={d} /> : null} />
      {judge ? <NextStep mine={judge.mine} holder={judge.mine ? null : judge.reviewer} text={`${judge.title} is closed. The result must be reviewed.`}><Link className={LINK} href={`/bidding/${judge.id}`}>Open the lot</Link></NextStep>
        : due ? <NextStep text={`The time for ${due.title} is over. Close it.`}><Link className={LINK} href={`/bidding/${due.id}`}>Open the lot</Link></NextStep>
        : checkMe ? <NextStep mine text={`Check the account ${checkMe.name}.`}><Link className={LINK} href="/bidding?view=accounts">Open the accounts</Link></NextStep>
        : <NextStep idle text={active.some((l) => l.state === 'published') ? 'Lots are open for offers. Nothing waits for you.' : 'No lot is open.'} />}
      <StatTiles items={[{ label: 'Open for offers', value: active.filter((l) => l.state === 'published').length }, { label: 'To be reviewed', value: active.filter((l) => l.state === 'closed').length, tone: judge ? 'warn' : undefined }, { label: 'Awarded', value: d.listings.filter((l) => l.state === 'awarded').length }]} />
      <Tabs current={view} tabs={views.map(([key, label, count]) => ({ key, label, href: `/bidding?view=${key}`, count: count || undefined }))} />
      {view === 'accounts' ? <Section title="Accounts" count={d.accounts.length}><List rows={d.accounts} keep={30} empty="No account is registered.">{(a) => <div key={a.id} id={a.id}><Row emphasis={a.can_check && a.state === 'checking'}><div className="flex flex-wrap justify-between gap-2"><p className="font-semibold">{a.name} <span className="num font-normal text-muted">{a.ref}</span> {a.is_company ? <Badge tone="gold">Luxurycon</Badge> : null}</p><StateBadge kind="bd_check" state={a.state} /></div><p className="text-muted">{a.contact}</p>{a.verified_note ? <p className="text-muted">{a.verified_note}{a.verified_by_name ? ` (${a.verified_by_name})` : ''}</p> : null}{a.can_check ? <Buttons><Do op="bidding.account" size="sm" variant={a.state === 'checking' ? 'primary' : 'quiet'} base={{ account_id: a.id }} label={a.state === 'checking' ? 'Check' : 'Change the check'} title={`Check ${a.name}`} fields={[pick('state', 'Result', [{ value: 'active', label: 'May take part' }, { value: 'blocked', label: 'Blocked' }], { required: true }), note('What you compared')]} /></Buttons> : null}</Row></div>}</List></Section>
        : view === 'rules' ? <Section title="Rules" count={d.rules.length}><List rows={d.rules} empty="No rules are approved. A lot cannot open without them.">{(r) => <div key={r.id} id={r.id}><Row emphasis={Boolean(r.request_id) && r.state === 'review'}><div className="flex flex-wrap justify-between gap-2"><p className="font-semibold">{r.name}, version {r.revision}</p><StateBadge kind="bd_check" state={r.state} /></div><RequestLink id={r.state === 'review' ? r.request_id : null} /></Row><RuleFacts r={r} /></div>}</List></Section>
        : <Section title="Lots" count={active.length}><List rows={d.listings} keep={20} first={(l) => ['draft', 'published', 'closed'].includes(l.state)} empty="No lot is prepared.">{(l) => <RowLink key={l.id} href={`/bidding/${l.id}`} refText={l.ref} title={l.title} emphasis={l.mine && l.state === 'closed'} meta={<><span>{DIRECTION[l.direction]}</span><span className="num">{l.offers} {Number(l.offers) === 1 ? 'offer' : 'offers'}</span><span>Reviewer: {l.reviewer}</span></>} right={<><StateBadge kind="bd_listing" state={l.state} /><span className="num text-muted">{l.state === 'draft' ? 'Opens' : 'Ends'} {fmtDateTime(l.state === 'draft' ? l.opens_at : l.closes_at)}</span></>} />}</List></Section>}
    </>
  );
}
