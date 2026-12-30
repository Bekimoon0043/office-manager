import type { Approval } from '@/lib/types';
import { fmtDate, fmtDateTime, fmtMoney } from '@/lib/format';

/** The plain name of a stored key: "bid_deadline" is "Bid deadline". Keys that are words stay as they are. */
const words = (k: string) => { const s = k.replace(/_id$/, '').replace(/_/g, ' '); return s.charAt(0).toUpperCase() + s.slice(1); };
const NAMES: Record<string, string> = { pm_id: 'Proposed project owner', milestone_due: 'First milestone due', client_evidence: 'Client evidence', key: 'Setting', value: 'New value', prior_value: 'Current value' };
const MONEY = /allowance|amount|cost$|contract_value/;

/**
 * The simple facts of a request, for a quick look. Codes, addresses and nested data are left to
 * the record, which words them in full.
 */
export function requestFacts(a: Approval, people: Map<string, string>): Array<[string, string]> {
  const currency = typeof a.payload?.currency === 'string' ? a.payload.currency : null;
  const out: Array<[string, string]> = [];
  for (const [k, v] of Object.entries(a.payload ?? {})) {
    if (v === null || v === '' || typeof v === 'object' || k === 'currency') continue;
    const s = String(v);
    let shown: string | null = null;
    if (typeof v === 'boolean') shown = v ? 'Yes' : 'No';
    else if (typeof v === 'number') shown = MONEY.test(k) ? fmtMoney(v, currency) : s;
    else if (/^[0-9a-f]{8}-[0-9a-f-]{27}$/i.test(s)) shown = people.get(s) ?? null;
    else if (/^\d{4}-\d{2}-\d{2}T/.test(s)) shown = fmtDateTime(s);
    else if (/^\d{4}-\d{2}-\d{2}$/.test(s)) shown = fmtDate(s);
    else if (/^[a-z0-9]+([_.][a-z0-9]+)+$/i.test(s) || /^[0-9a-f]{40,}$/i.test(s)) shown = null;
    else shown = s;
    if (shown) out.push([NAMES[k] ?? words(k), shown]);
  }
  return out;
}
