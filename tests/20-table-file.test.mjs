// Volume 16: the table file is read in the browser. Nothing in it may be changed, guessed or dropped silently.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { parseTable } from '../lib/table-file.ts';

const read = (s) => parseTable(new TextEncoder().encode(s).buffer);

test('commas, semicolons, tabs, quotes, line breaks inside a value and a byte mark', () => {
  assert.deepEqual(read('\uFEFFNo,Name\r\n1,"Abay, ""Steel"""\r\n2,"two\nlines"\r\n'), { columns: ['No', 'Name'], rows: [{ No: '1', Name: 'Abay, "Steel"' }, { No: '2', Name: 'two\nlines' }] });
  assert.deepEqual(read('No;Amount\n007;1,200.50').rows, [{ No: '007', Amount: '1,200.50' }]); assert.deepEqual(read('No\tName\n1\tአበበ').rows, [{ No: '1', Name: 'አበበ' }]);
});

test('an empty line in the middle is kept and counted, empty lines at the end are not', () => {
  assert.deepEqual(read('No,Name\n1,a\n,\n2,b\n,\n\n').rows.map((r) => r.No), ['1', '', '2']); assert.deepEqual(read('No,Name\n1,a\n\n2,b').rows.map((r) => r.No), ['1', '', '2']);
  assert.deepEqual(read('No,Name\n1').rows, [{ No: '1', Name: '' }]);
});

test('what cannot be read with certainty is refused in words', () => {
  for (const [s, re] of [['', /empty/], ['No,Name', /no rows/], ['No,No\n1,2', /called "No"/], ['No,,Name\n1,2,3', /no name/], ['No,Name\n1,a,b', /Line 2/], ['No,Name\n1,"a', /never closed/], [`No\n${'1\n'.repeat(1001)}`, /1,000/]]) assert.match(read(s).problem ?? '', re, s.slice(0, 20));
  assert.match(parseTable(new Uint8Array([78, 111, 10, 0xe9, 0x20]).buffer).problem, /letters/); assert.match(read('PK\u0000\u0001').problem, /not a CSV/);
});
