/**
 * The local checks of the Volume 18 form package: what one entry can prove about itself, before
 * anybody reviews it. They compare the numbers and dates of a single form. They never read another
 * record, approve anything or replace the review the catalogue names.
 */
export type CheckField = { key: string; label: string; type: string; required: boolean; choices?: string[] | null };
export type CheckResult = {
  /** required answers that are still empty */
  missing: string[];
  /** answers that contradict each other or the rule of the form */
  problems: string[];
  /** what the numbers come to */
  results: Array<{ label: string; value: number }>;
};

const NUMBER = /^-?\d{1,12}(\.\d{1,6})?$/;
const NUMERIC = ['positive', 'nonnegative', 'amount', 'signed_amount', 'integer', 'positive_integer', 'percent'];
/** Half a unit in the sixth decimal place: the catalogue keeps six. */
const EPS = 0.000001;
const round = (n: number) => { const v = Number(n.toFixed(6)); return Object.is(v, -0) ? 0 : v; };
export const inWords = (n: number) => new Intl.NumberFormat('en-US', { maximumFractionDigits: 6 }).format(round(n));

function realDate(v: string) {
  if (!/^\d{4}-\d\d-\d\d$/.test(v)) return false;
  const d = new Date(`${v}T00:00:00Z`);
  return Number.isFinite(d.getTime()) && d.toISOString().slice(0, 10) === v;
}

/** The numbers a form needs before its calculation means anything. */
type Sum = Array<[key: string, sign: 1 | -1]>;
const sum = (expr: string): Sum => expr.split(' ').map((k) => (k.startsWith('-') ? [k.slice(1), -1] : [k, 1]));

type Rule = (t: {
  /** the total of a sum, or null while one of its numbers is missing */
  of: (expr: string) => number | null; n: (key: string) => number | null; text: (key: string) => string;
  show: (label: string, value: number | null) => void; stop: (when: boolean, message: string) => void;
}) => void;

/** Two sides of a count that must meet. */
const balance = (expr: string, label: string, message: string): Rule => ({ of, show, stop }) => {
  const v = of(expr);
  show(label, v);
  stop(v !== null && Math.abs(v) > EPS, v === null ? '' : `${message} The difference is ${inWords(v)}.`);
};
const notBelowZero = (expr: string, label: string, message: string): Rule => ({ of, show, stop }) => {
  const v = of(expr);
  show(label, v);
  stop(v !== null && v < -EPS, v === null ? '' : `${message} ${inWords(Math.abs(v))} too much.`);
};
const accepted = (whole: string): Rule => ({ n, stop }) => {
  const a = n('accepted'), w = n(whole);
  stop(a !== null && w !== null && a > w, 'More is accepted than was found on site.');
};

const RULES: Record<string, Rule> = {
  E07: balance('measured_amount -concession -offered_amount', 'Offer difference', 'The measured amount less the concession does not equal the offered amount.'),
  E09: accepted('observed'), Q02: accepted('completed'),
  F12: ({ n, stop }) => { const a = n('allocated'), r = n('received'); stop(a !== null && r !== null && a > r, 'More is allocated than was received.'); },
  F04: ({ n, show, stop }) => {
    const q = n('quantity'), u = n('unit_price'), s = n('stated_total');
    if (q === null || u === null) return;
    show('Quantity times unit price', q * u);
    stop(s !== null && Math.abs(q * u - s) > EPS, s === null ? '' : `The stated total differs from quantity times unit price by ${inWords(Math.abs(q * u - s))}. Check the tax basis and other charges.`);
  },
  F06: ({ n, text, of, show, stop }) => {
    const have = n('eligible_count'), need = n('required_count');
    stop(((have !== null && need !== null && have < need) || text('named_condition') === 'Missing') && !text('exception_ref'), 'The sourcing conditions are not met. Add the approved exception.');
    const left = of('available_budget -amount');
    show('Budget left after this selection', left);
    stop(left !== null && left < -EPS, 'The amount is above the available budget.');
  },
  F08: notBelowZero('payable -prior_paid -advance_applied -requested', 'Left to pay after this request', 'The request is above what remains to be paid.'),
  F10: notBelowZero('issued -verified_expenses -confirmed_return', 'Still outstanding', 'More is settled than was issued.'),
  I04: ({ of, show }) => show('Counted less expected', of('counted -opening -inbound outbound')),
  L06: notBelowZero('authorized -prior_commitments -proposed', 'Left after this commitment', 'The commitment is above the approved amount.'),
  L08: ({ of, show }) => show('Closing cash', of('opening inflows -outflows')),
  S04: notBelowZero('ordered -prior_received -delivered', 'Still to be delivered', 'More arrived than was ordered. This delivery needs a review.'),
  S05: balance('inspected -accepted -held -rejected', 'Inspection difference', 'Accepted, held and rejected do not add up to the inspected quantity.'),
  S06: balance('inspected -accepted -held -rejected', 'Inspection difference', 'Accepted, held and rejected do not add up to the inspected quantity.'),
  S07: ({ of, show, stop }) => {
    show('Free before this request', of('usable -reserved'));
    const left = of('usable -reserved -requested');
    stop(left !== null && left < -EPS, left === null ? '' : `Not enough is free. ${inWords(Math.abs(left))} short.`);
  },
  I05: balance('issued -used -returned -recoverable -loss', 'Unexplained material', 'Used, returned, recoverable and lost do not add up to what was issued.'),
  X04: balance('issued -used -returned -recoverable -loss', 'Unexplained material', 'Used, returned, recoverable and lost do not add up to what was issued.'),
  C02: balance('offered -accepted -pending -rejected -withdrawn', 'Unexplained value', 'Accepted, pending, rejected and withdrawn do not add up to the offer.'),
  R03: ({ n, of, show, stop }) => {
    const e = n('expected'), p = n('published'), c = n('complete');
    stop((c !== null && p !== null && c > p) || (p !== null && e !== null && p > e), 'The report counts contradict each other. Complete cannot be above published, and published cannot be above expected.');
    show('Not published', of('expected -published'));
  },
  R07: balance('opening new_cases reopened inbound -closed -outbound -actual_closing', 'Closing difference', 'The movements of the day do not lead to the actual closing count.'),
  R08: balance('due_count -excluded -unresolved -on_time -late -missing', 'Population difference', 'The groups do not add up to the count that was due.'),
  R01: ({ of, show }) => show('Behind plan, in points', of('planned_pct -accepted_pct')),
  R05: ({ of, show }) => show('Behind plan, in points', of('planned_pct -accepted_pct')),
  R06: ({ of, show }) => { const v = of('reserve -forecast_cash'); show('Missing to the reserve', v === null ? null : Math.max(0, v)); },
  Q08: ({ n, show, stop }) => {
    const w = n('weight'), v = n('verified_quantity'), p = n('planned_quantity');
    stop(v !== null && p !== null && v > p, 'More is verified than was planned. Check the approved scope.');
    show('Contribution, in points', w !== null && v !== null && p ? (w * v) / p : null);
  },
  U05: ({ n, of, show, stop }) => {
    balance('source -loaded -duplicates -omitted -quarantined', 'Row difference', 'Loaded, duplicate, omitted and quarantined rows do not add up to the source.')({ n, of, show, stop, text: () => '' });
    stop((n('quarantined') ?? 0) > 0, 'Rows are in quarantine. Resolve them before the import is accepted.');
  },
  X08: balance('planned -succeeded -failed -pending', 'Rollout difference', 'Succeeded, failed and pending do not add up to the planned installations.'),
  X09: notBelowZero('seats -active -requested', 'Seats left', 'There are not enough seats.'),
  X11: notBelowZero('capacity -confirmed -active_holds -requested', 'Places left', 'There are not enough places.'),
};

const ORDER: Array<[string, string]> = [['start', 'end'], ['start', 'due'], ['start_date', 'end_date'], ['period_start', 'period_end'], ['dispatch_time', 'received_at']];

export function checkForm(id: string, fields: CheckField[], data: Record<string, string | undefined>): CheckResult {
  const missing: string[] = [], problems: string[] = [], results: CheckResult['results'] = [];
  const byKey = new Map(fields.map((f) => [f.key, f]));
  const text = (k: string) => String(data[k] ?? '').trim();
  const name = (k: string) => byKey.get(k)?.label ?? k.replaceAll('_', ' ');
  const need = (k: string) => { if (byKey.has(k) && !text(k) && !missing.includes(name(k))) missing.push(name(k)); };
  const stop = (when: boolean, message: string) => { if (when && !problems.includes(message)) problems.push(message); };

  for (const f of fields) {
    const v = text(f.key);
    if (!v) { if (f.required) need(f.key); continue; }
    if (f.type === 'choice') stop(Boolean(f.choices?.length) && !f.choices!.includes(v), `${f.label}: choose one of the listed answers.`);
    if (f.type === 'currency') stop(!/^[A-Z]{3}$/i.test(v), `${f.label}: use three letters, such as ETB.`);
    if (f.type === 'date') stop(!realDate(v), `${f.label}: this date does not exist.`);
    if (f.type === 'timestamp') stop(!realDate(v.slice(0, 10)) || !/^T([01]\d|2[0-3]):[0-5]\d/.test(v.slice(10)), `${f.label}: enter a date and a time.`);
    if (NUMERIC.includes(f.type)) {
      const n = Number(v);
      stop(!NUMBER.test(v), `${f.label}: enter a number with at most six decimal places.`);
      if (!Number.isFinite(n)) continue;
      stop(f.type !== 'signed_amount' && n < 0, `${f.label} cannot be negative.`);
      stop(f.type.startsWith('positive') && n === 0, `${f.label} must be above zero.`);
      stop(f.type.includes('integer') && !Number.isInteger(n), `${f.label} must be a whole number.`);
      stop(f.type === 'percent' && n > 100, `${f.label} cannot be above 100.`);
    }
  }
  for (const [a, b] of ORDER) if (byKey.has(a) && byKey.has(b) && text(a) && text(b)) stop(text(a) > text(b) || (a === 'start' && text(a) === text(b)), `${name(b)} must come after ${name(a).toLowerCase()}.`);

  if (text('funding_needed') === 'Yes') need('finance_ref');
  switch (id) {
    case 'A06':
      need('burook_consent'); need('samuel_consent'); if (text('mode') === 'Single') need('action_ref');
      stop(Boolean(text('burook_consent')) && text('burook_consent') === text('samuel_consent'), 'Each manager confirms separately. The two references must differ.');
      break;
    case 'P03': stop(Boolean(text('technical_owner')) && text('technical_owner') === text('finance_owner'), 'The technical and the financial owner must be two people.'); break;
    case 'P09': if (text('result') === 'Return') need('correction_due'); break;
    case 'F02': if (text('classification') === 'Technical') need('specification_revision'); break;
    case 'F03': if (text('mandatory_source') === 'Yes') need('named_sources'); break;
    case 'S03': case 'I01':
      if (text('cost_status') === 'Verified') { need('currency'); need('cost'); } else stop(Boolean(text('cost')), 'The cost is not verified. Leave it empty.');
      break;
    case 'A02':
      stop(Boolean(text('correct_holder')) && text('correct_holder') !== 'Yes', 'The document does not name the right holder.');
      stop(Boolean(text('next_reminder') && text('new_expiry')) && text('next_reminder') >= text('new_expiry'), 'The next reminder must come before the new expiry date.');
      break;
    case 'S08': stop(Boolean(text('origin')) && text('origin') === text('destination'), 'The goods must go to another place than the one they leave.'); break;
    case 'E02': stop(Boolean(text('author')) && text('author') === text('checker'), 'The checker cannot be the author.'); break;
    case 'F10': if (Number(text('confirmed_return')) > 0) need('return_proof'); break;
    case 'S13': stop(Boolean(text('service_date') && text('next_review')) && text('next_review') < text('service_date'), 'The next review cannot be before the service date.'); break;
  }

  const n = (k: string) => { const v = text(k); return v && NUMBER.test(v) ? Number(v) : null; };
  const of = (expr: string) => sum(expr).reduce<number | null>((t, [k, s]) => { const v = n(k); return t === null || v === null ? null : t + s * v; }, 0);
  RULES[id]?.({ of, n, text, stop, show: (label, value) => { if (value !== null && Number.isFinite(value)) results.push({ label, value: round(value) }); } });
  return { missing, problems, results };
}

/** True when the form has more to check than its required answers. */
export const calculates = (id: string) => id in RULES;
