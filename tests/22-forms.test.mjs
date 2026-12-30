// Volume 18: the checking rules of the form package, its ten practice records and the blank Word files.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { checkForm } from '../lib/forms/checks.ts';
import { wordFile } from '../lib/forms/word.ts';
import { createDb } from './helpers/db.mjs';

const practice = JSON.parse(readFileSync(new URL('../lib/forms/practice.json', import.meta.url)));
const db = await createDb();
const forms = new Map((await db.q('select id, code, title, grp, fields from public.form_definitions order by id')).map((f) => [f.id, f]));
test.after(() => db.close());

test('the ten practice records give the results that the package states', () => {
  assert.equal(practice.length, 10);
  const got = practice.map((r) => ({ form: r.form, ...checkForm(r.form, forms.get(r.form).fields, r.values) }));
  const nth = (id, n = 0) => got.filter((x) => x.form === id)[n];
  for (const x of got) assert.deepEqual(x.missing, [], `${x.form} is complete`);
  for (const id of ['F03', 'S05', 'C02', 'R07']) assert.deepEqual(nth(id).problems, [], id);
  assert.deepEqual(nth('F04', 0).problems, []); assert.equal(nth('F04', 1).problems.length, 1);
  assert.equal(nth('S07').problems.length, 1); assert.equal(nth('U05').problems.length, 1);
  assert.ok(nth('F04', 0).results.some((r) => r.value === 300000)); assert.ok(nth('F04', 1).results.some((r) => r.value === 306000));
  assert.ok(nth('S07').results.some((r) => r.value === 7)); assert.ok(nth('R03').results.some((r) => r.value === 1)); assert.ok(nth('Q08').results.some((r) => r.value === 26.25)); assert.deepEqual(nth('R07').results.map((r) => r.value), [0]);
});

test('an empty form names what is needed and claims nothing', () => {
  assert.equal(forms.size, 168);
  for (const f of forms.values()) {
    const r = checkForm(f.id, f.fields, {});
    assert.deepEqual(r.problems, [], f.id); assert.deepEqual(r.results, [], f.id);
    for (const x of f.fields.filter((x) => x.required)) assert.ok(r.missing.includes(x.label), `${f.id} ${x.key}`);
  }
});

test('the Word file is a sound package with one page for each form, and text in it cannot become markup', () => {
  const all = [...forms.values()].map((f) => ({ ...f, startedBy: 'A', reviewedBy: 'B', control: '<b> & "x"', filing: null }));
  const file = Buffer.from(wordFile(all, 'All forms'));
  const names = [], parts = {}; let at = 0;
  while (file.readUInt32LE(at) === 0x04034b50) {
    const size = file.readUInt32LE(at + 18), n = file.readUInt16LE(at + 26), x = file.readUInt16LE(at + 28), name = file.toString('utf8', at + 30, at + 30 + n);
    names.push(name); parts[name] = file.toString('utf8', at + 30 + n + x, at + 30 + n + x + size); at += 30 + n + x + size;
  }
  assert.equal(file.readUInt32LE(at), 0x02014b50); assert.equal(file.readUInt16LE(file.length - 12), names.length);
  assert.ok(names.includes('[Content_Types].xml')); const doc = parts['word/document.xml'];
  assert.ok(doc.includes('&lt;b&gt; &amp;') && !doc.includes('<b> &'));
  for (const f of forms.values()) assert.ok(doc.includes(f.code), f.code);
  const open = []; for (const [, close, tag, self] of doc.matchAll(/<(\/)?([\w:]+)[^>]*?(\/)?>/g)) { if (self) continue; if (close) assert.equal(open.pop(), tag); else open.push(tag); } assert.deepEqual(open, []);
});
