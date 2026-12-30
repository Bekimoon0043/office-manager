/** What the Volume 18 package says about single forms, in plain words. */
export const FILING_NOTES: Record<string, string> = {
  P05: 'Private reminders stay private and never enter the shared office register. Project tasks follow the access of their project.',
  F12: 'Advance under A10, interim payment A11, final payment A12, retention A13 or A65, reimbursement A14.',
  B02: 'Technical offer under P05, financial offer P11, animation P07 and preliminary design P06.',
  Q01: 'Master program under A48, detailed program under A49.',
  Q02: 'Workshop records under A41, site records under A42.',
  Q04: 'Commissioning records under A57.',
  A03: 'Reports that belong to no project stay with the process that owns them.',
  X: 'Customer event and bid data stay with their product. Only approved summaries are filed centrally.',
};
export const filingNote = (id: string) => FILING_NOTES[id] ?? FILING_NOTES[id[0]] ?? null;

export const LINE_NOTES: Record<string, string> = {
  F04: 'One line for each supplier, lot, offer, revision and item. A supplier counts once within a lot.',
  E04: 'One line for each party that must receive it. Each receipt is followed on its own.',
  S04: 'One line for each shipment, order line, item, lot and condition.',
  C02: 'Agree the figures for each offer revision and currency.',
  T01: 'One decision for each person who must decide, for each attempt and revision.',
};

/** "Finance ref" in the catalogue reads "Finance reference" on paper and on screen. */
export const fieldLabel = (label: string) => label.replace(/\bref\b/i, 'reference').replace(/\bpct\b/i, 'percent');

export const FIELD_HINT: Record<string, string> = {
  date: 'date', timestamp: 'date and time', amount: 'amount', signed_amount: 'amount, may be negative', currency: 'three letters, such as ETB', percent: '0 to 100',
  positive: 'number above zero', nonnegative: 'number', integer: 'whole number', positive_integer: 'whole number, at least 1',
};

/** The fourteen forms of the optional functions also have starting texts. */
export const hasStarters = (id: string) => id[0] === 'X';
