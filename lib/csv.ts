const local = new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Addis_Ababa', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' });
const FIRST = ['ref', 'code', 'title', 'name'];
const HEAD: Record<string, string> = { num: 'value', den: 'out of', at: 'time' };

/** One cell. Times are company time. A text that a spreadsheet would run as a formula is stored as plain text. */
function cell(v: unknown): string {
  if (v === null || v === undefined) return '';
  if (typeof v === 'number' || typeof v === 'boolean') return String(v);
  let s = typeof v === 'object' ? JSON.stringify(v) : String(v);
  if (/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}.*(Z|[+-]\d{2}:\d{2})$/.test(s)) s = local.format(new Date(s)).replace(',', '');
  if (/^\s*[=+\-@\t\r]/.test(s) && !/^-?\d+(\.\d+)?$/.test(s)) s = `'${s}`;
  return /[",\r\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
}

export function toCsv(head: Record<string, unknown>, rows: Array<Record<string, unknown>>): string {
  const found = [...new Set(rows.flatMap((r) => Object.keys(r)))].filter((k) => k !== 'id' && !k.endsWith('_id'));
  const columns = [...FIRST.filter((k) => found.includes(k)), ...found.filter((k) => !FIRST.includes(k))];
  const lines = [...Object.entries(head), [], columns.map((c) => HEAD[c] ?? c.replace(/_/g, ' ')), ...rows.map((r) => columns.map((c) => r[c]))];
  // the mark at the start makes Excel read Amharic text correctly
  return '\uFEFF' + lines.map((l) => l.map(cell).join(',')).join('\r\n') + '\r\n';
}
