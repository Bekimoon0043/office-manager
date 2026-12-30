export type Parsed = { columns: string[]; rows: Array<Record<string, string>> };

/** Reads a comma, semicolon or tab separated table. Values stay exactly as they stand in the file. */
export function parseTable(data: ArrayBuffer): Parsed | { problem: string } {
  let s: string;
  try { s = new TextDecoder('utf-8', { fatal: true }).decode(data); } catch { return { problem: 'The letters of this file cannot be read. In Excel, choose Save as and then CSV UTF-8.' }; }
  if (s.includes('\u0000')) return { problem: 'This is not a CSV file. In Excel, choose Save as and then CSV UTF-8.' };
  const lines: string[][] = []; let row: string[] = [], value = '', quoted = false, touched = false;
  // the separator is the one used most in the first line, outside quotation marks
  const first = s.slice(0, (s.search(/\r?\n/) + 1 || s.length + 1) - 1).replace(/"[^"]*"/g, '');
  const sep = [',', ';', '\t'].sort((a, b) => first.split(b).length - first.split(a).length)[0];
  const endRow = () => { row.push(value); lines.push(row); row = []; value = ''; touched = false; };
  for (let i = 0; i < s.length; i++) {
    const c = s[i];
    if (quoted) { if (c === '"') { if (s[i + 1] === '"') { value += '"'; i++; } else quoted = false; } else value += c; continue; }
    if (c === '"' && value === '') { quoted = true; touched = true; } else if (c === sep) { row.push(value); value = ''; touched = true; } else if (c === '\n' || c === '\r') { if (c === '\r' && s[i + 1] === '\n') i++; endRow(); } else { value += c; touched = true; }
  }
  if (quoted) return { problem: 'A quotation mark in this file is never closed. Correct the source and export it again.' };
  if (touched || row.length) endRow();
  const columns = (lines.shift() ?? []).map((c) => c.trim());
  while (columns.length && columns[columns.length - 1] === '') columns.pop();
  if (!columns.length) return { problem: 'The file is empty.' };
  if (columns.some((c) => !c)) return { problem: 'A column has no name. Name every column in the first line.' };
  const twice = columns.find((c, i) => columns.indexOf(c) !== i); if (twice) return { problem: `Two columns are called "${twice}". Give each its own name.` };
  // empty lines at the end are left by the spreadsheet; one in the middle is kept and counted
  while (lines.length && lines[lines.length - 1].every((x) => !x.trim())) lines.pop();
  if (!lines.length) return { problem: 'The file has no rows under the column names.' };
  if (lines.length > 1000) return { problem: `The file has ${lines.length} rows. One import holds at most 1,000.` };
  const long = lines.findIndex((l) => l.slice(columns.length).some((x) => x.trim())); if (long >= 0) return { problem: `Line ${long + 2} has more values than there are columns.` };
  return { columns, rows: lines.map((l) => Object.fromEntries(columns.map((c, i) => [c, l[i] ?? '']))) };
}
