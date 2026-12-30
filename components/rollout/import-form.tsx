'use client';

import * as React from 'react';
import { choose } from '@/lib/stock';
import { CONTENT, TARGETS, TARGETS_OF } from '@/lib/rollout';
import { parseTable, type Parsed } from '@/lib/table-file';
import { Action, type FieldSpec } from '@/components/action';
import { Field, Input, Select } from '@/components/ui/form';

const text = (name: string, label: string, o: Partial<FieldSpec> = {}): FieldSpec => ({ name, label, required: true, ...o });

/** The file is read in the browser. It becomes rows in the staging area, nothing else. */
export function ImportForm({ release, batches }: { release: string; batches: Array<{ id: string; code: string; title: string }> }) {
  const id = React.useId();
  const [file, setFile] = React.useState<{ name: string; data: Parsed } | null>(null);
  const [problem, setProblem] = React.useState<string | null>(null);
  const [batch, setBatch] = React.useState(batches.length === 1 ? batches[0].id : '');
  const chosen = batches.find((b) => b.id === batch);
  async function read(list: FileList | null) {
    setFile(null); setProblem(null);
    const f = list?.[0]; if (!f) return;
    if (f.size > 900_000) { setProblem('This file is too large. Split it into files of at most 1,000 rows.'); return; }
    const r = parseTable(await f.arrayBuffer());
    if ('problem' in r) { setProblem(r.problem); return; }
    if (JSON.stringify(r.rows).length > 900_000) { setProblem('This file is too large. Split it into smaller files.'); return; }
    setFile({ name: f.name, data: r });
  }
  const fields = React.useMemo<FieldSpec[]>(() => {
    if (!file || !chosen) return [];
    const columns = file.data.columns.map((c) => ({ value: c, label: c })), kinds = TARGETS_OF[chosen.code] ?? ['linked'];
    return [
      text('target', 'What the rows are', { type: 'select', defaultValue: kinds.length === 1 ? kinds[0] : '', options: kinds.map((k) => ({ value: k, label: TARGETS[k] })), help: 'Work that has its own page is entered there first and then linked here by its number.' }),
      text('content', 'Which part', { type: 'select', options: choose(CONTENT), defaultValue: 'opening' }), text('source_system', 'Name of the old register', { help: 'Use the same name for every later extract of it.' }), text('key_column', 'Column with the number of each record', { type: 'select', options: columns, help: 'The position of a row is not a number.' }),
      text('expected_rows', 'Rows the source should have', { type: 'number', help: `The file has ${file.data.rows.length}. Count them in the source, not here.` }),
      { name: 'totals', label: 'Control totals', type: 'rows', columns: [{ name: 'label', label: 'Name', optional: true }, { name: 'column', label: 'Column to add up', options: columns }, { name: 'expected', label: 'Total in the source' }, { name: 'by', label: 'Only where this column', options: columns, optional: true }, { name: 'value', label: 'has this value', optional: true }], help: 'For amounts, one total for each currency.' },
      text('location', 'Where the untouched source is kept'), { name: 'document_file', label: 'Copy of the source', type: 'files', register: { target: 'document_id', fixedClass: 'FILE.C09', single: true } }, text('extracted_at', 'Taken from the source at', { type: 'datetime' }), text('cutoff_at', 'Includes everything up to', { type: 'datetime' }),
      text('last_event', 'Last entry it includes', { required: false, help: 'It settles entries with the same time.' }), text('period_from', 'Records from', { type: 'date', required: false }), text('period_until', 'Records until', { type: 'date', required: false }),
      text('custodian_id', 'Who keeps the source', { type: 'person' }), text('owner_id', 'Who owns these records', { type: 'person' }), text('reviewer_id', 'Who reviews the import', { type: 'person', help: 'Somebody other than you and the owner.' }),
    ];
  }, [file, chosen]);
  return (
    <div className="grid gap-4 px-4 py-4 sm:grid-cols-2 sm:px-5">
      <Field id={`${id}-b`} label="Kind of records" required><Select id={`${id}-b`} value={batch} onChange={(e) => setBatch(e.target.value)}><option value="">Choose</option>{batches.map((b) => <option key={b.id} value={b.id}>{b.title}</option>)}</Select></Field>
      <Field id={`${id}-f`} label="Table file (CSV)" required help="In Excel: Save as, CSV UTF-8. The first line holds the column names." error={problem}><Input id={`${id}-f`} type="file" accept=".csv,.tsv,.txt,text/csv" aria-describedby={`${id}-f-help`} onChange={(e) => void read(e.target.files)} /></Field>
      {file && chosen ? <div className="flex flex-wrap items-center gap-3 sm:col-span-2"><Action key={`${file.name}-${chosen.id}`} label="Describe the source" variant="primary" operation="rollout.import" base={{ release_id: release, item_id: chosen.id, rows: file.data.rows }} description="The rows wait in a staging area. No record changes and nobody is reminded." redirectTo="/rollout/imports/{load_id}" fields={fields} submitLabel="Start the import" /><p className="text-sm text-muted"><span className="num">{file.data.rows.length}</span> rows and <span className="num">{file.data.columns.length}</span> columns read from {file.name}</p></div> : null}
    </div>
  );
}
