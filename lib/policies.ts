// Policy settings in plain words. Everything comes from the description stored with the setting; its codes stay out of sight.
import { fmtMoney, fmtNumber } from '@/lib/format';

const CODE = /"([a-z][a-z_]*)"/;
const DAYS = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
const upper = (s: string) => s.charAt(0).toUpperCase() + s.slice(1);
const lower = (s: string) => s.charAt(0).toLowerCase() + s.slice(1);
/** without rule numbers, setting names and examples written as code */
const clean = (s: string) => s.replace(/, for example \{[^}]*\}/g, '').replace(/ of [a-z]+\.[a-z_]+/g, '').replace(/ \([A-Z]\d+\)/g, '').replace(/ [A-Z]\d+-[A-Z]\d+/g, '').trim();

/** The choices a description explains: "code": meaning. */
export function choicesOf(description: string): Array<{ value: string; label: string }> {
  return [...description.matchAll(/"([a-z][a-z_]*)"(:| (?=[a-z]))/g)].map((m) => {
    const rest = clean(description.slice(m.index + m[0].length)).split(/\. |\.$|, "/)[0].trim();
    return { value: m[1], label: upper(rest) };
  });
}

/** The name of a setting and what else is worth knowing about it. `all`: every description, to word a rule named in another setting. */
export function plain(key: string, description: string, all: string[] = []): { title: string; note: string } {
  if (key.startsWith('decision.') && description.includes(': ')) {
    const at = description.indexOf(': ');
    return { title: description.slice(0, at), note: clean(description.slice(at + 2)) };
  }
  const choices = choicesOf(description);
  if (choices.length > 1) return { title: clean(description.slice(0, description.search(CODE)).trim().replace(/[:.]$/, '')), note: `Choices: ${choices.map((c) => lower(c.label)).join('; ')}.` };
  const known = all.flatMap(choicesOf);
  const text = clean(description).replace(new RegExp(CODE, 'g'), (whole, code: string) => { const k = known.find((c) => c.value === code); return k ? `“${lower(k.label)}”` : whole; });
  const end = text.indexOf('. ');
  return end < 0 ? { title: text.replace(/\.$/, ''), note: '' } : { title: text.slice(0, end), note: text.slice(end + 2) };
}

/** A stored value in words. Amounts per currency are written as amounts. */
export function inWords(v: unknown, description: string): string {
  if (typeof v === 'boolean') return v ? 'Yes' : 'No';
  if (v === null || v === undefined || v === '') return 'Not set';
  if (Array.isArray(v)) return v.length ? v.map((x) => inWords(x, '')).join(', ') : 'None';
  if (typeof v === 'object') { const rows = Object.entries(v); return rows.length ? rows.map(([k, x]) => (typeof x === 'number' && /^[A-Z]{3}$/.test(k) ? fmtMoney(x, k) : `${k}: ${inWords(x, '')}`)).join(', ') : 'No limit set'; }
  if (typeof v === 'number') return description.includes('1 = Monday') ? DAYS[v - 1] ?? String(v) : fmtNumber(v);
  return choicesOf(description).find((c) => c.value === v)?.label ?? String(v);
}
