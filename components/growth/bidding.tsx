import { toLocalInput } from '@/lib/format';
import type { BidRule, BiddingHome, Listing } from '@/lib/growth/types';
import { Do } from '@/components/growth/shared';
import { moment } from '@/components/contracts/shared';
import { note, pick, text } from '@/components/engineering/shared';
import { number } from '@/components/stock/shared';
import { Facts } from '@/components/ui/display';

export const DIRECTION: Record<string, string> = { highest: 'The highest offer leads', lowest: 'The lowest offer leads' };

export function RuleFacts({ r }: { r: BidRule }) {
  return <Facts items={[['Leading offer', DIRECTION[r.direction]], ['Equal offers', r.tie_rule === 'earliest' ? 'The earlier one leads' : 'The reviewer decides'], ['Same second', r.second_rule === 'receipt' ? 'The order of receipt decides' : 'The reviewer decides'], ['Withdrawing', r.withdrawal === 'never' ? 'Not allowed' : 'Allowed until the end'], ['Late offers', r.extend_minutes ? `The end moves by ${r.extend_minutes} minutes` : 'The end never moves'], ['Fees', r.fees], ['Disputes', r.disputes]]} />;
}
export function ListingButton({ d, l }: { d: Pick<BiddingHome, 'accounts' | 'rules' | 'reviewers' | 'documents'>; l?: Listing }) {
  const long = (name: string, label: string, v?: string) => ({ ...note(label, true, name), defaultValue: v ?? '' });
  return <Do op="bidding.listing" kit="listing" base={l ? { listing_id: l.id } : undefined} label={l ? 'Change' : 'Prepare a lot'} title={l ? 'Change the lot' : 'Prepare a lot'} variant={l ? undefined : 'primary'} redirectTo={l ? undefined : '/bidding/{listing_id}'} description="Another operator checks and publishes it. After that nothing on it changes." fields={[
    pick('seller_id', 'Opened by', d.accounts.filter((a) => a.state === 'active').map((a) => ({ value: a.id, label: a.name })), { required: true, defaultValue: l?.seller_id ?? '' }), pick('rule_id', 'Rules', d.rules.filter((r) => r.state === 'approved').map((r) => ({ value: r.id, label: `${r.name}, version ${r.revision}` })), { required: true, defaultValue: l?.rule_id ?? '' }), text('title', 'Title', l?.title, { required: true }), long('description', 'Description', l?.description), long('ownership', 'Proof of ownership or authority', l?.ownership), pick('document_id', 'Document', d.documents, { defaultValue: l?.document_id ?? '' }),
    text('location', 'Where it is', l?.location, { required: true }), number('quantity', 'Quantity', l?.quantity ?? 1), text('unit', 'Unit', l?.unit ?? 'piece', { required: true }), long('condition', 'Condition', l?.condition), long('uncertain', 'What we do not know', l?.uncertain), long('inspection', 'Looking at it before the offer', l?.inspection), text('currency', 'Currency', l?.currency ?? 'ETB', { required: true }), text('limit_amount', 'Limit', l?.limit_amount, { type: 'number', help: 'The lowest amount to sell for, or the highest to buy for.' }), text('step', 'Smallest step between offers', l?.step, { type: 'number' }), long('eligibility', 'Who can take part', l?.eligibility),
    moment('opens_at', 'Opens', { defaultValue: toLocalInput(l?.opens_at) }), moment('closes_at', 'Ends', { defaultValue: toLocalInput(l?.closes_at) }), pick('reviewer_id', 'Independent reviewer', d.reviewers, { required: true, defaultValue: l?.reviewer_id ?? '' }),
  ]} />;
}
