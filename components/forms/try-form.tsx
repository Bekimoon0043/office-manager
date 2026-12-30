'use client';

import * as React from 'react';
import { checkForm, type CheckField } from '@/lib/forms/checks';
import { FIELD_HINT, fieldLabel } from '@/lib/forms/guide';
import { CheckPanel } from '@/components/forms/check-panel';
import { Button } from '@/components/ui/button';
import { Field, Input, Select, Textarea } from '@/components/ui/form';

export type Example = { name: string; values: Record<string, string> };

/** A form to practise on. It checks what is typed and saves nothing. */
export function TryForm({ id, fields, examples }: { id: string; fields: CheckField[]; examples: Example[] }) {
  const [data, setData] = React.useState<Record<string, string>>({});
  const touched = Object.values(data).some(Boolean);
  const check = React.useMemo(() => checkForm(id, fields, data), [id, fields, data]);
  const set = (key: string, value: string) => setData((s) => ({ ...s, [key]: value }));
  return (
    <div className="px-4 py-4 sm:px-5">
      <div className="mb-4 flex flex-wrap items-center gap-2 empty:hidden">
        {examples.map((x) => <Button key={x.name} size="sm" variant="secondary" onClick={() => setData(x.values)}>{x.name}</Button>)}
        {touched ? <Button size="sm" variant="quiet" onClick={() => setData({})}>Clear</Button> : null}
      </div>
      <div className="grid gap-x-5 gap-y-4 sm:grid-cols-2">
        {fields.map((f) => {
          const key = `try-${f.key}`, value = data[f.key] ?? '', on = (e: { target: { value: string } }) => set(f.key, e.target.value);
          return (
            <Field key={f.key} id={key} label={fieldLabel(f.label)} required={f.required} className={f.type === 'memo' ? 'sm:col-span-2' : ''}>
              {f.type === 'choice' && f.choices?.length ? <Select id={key} value={value} onChange={on}><option value="">Choose…</option>{f.choices.map((c) => <option key={c}>{c}</option>)}</Select>
                : f.type === 'memo' ? <Textarea id={key} rows={2} value={value} onChange={on} />
                  : <Input id={key} value={value} onChange={on} type={f.type === 'date' ? 'date' : f.type === 'timestamp' ? 'datetime-local' : 'text'} inputMode={['text', 'date', 'timestamp', 'currency'].includes(f.type) ? undefined : 'decimal'} placeholder={['date', 'timestamp'].includes(f.type) ? undefined : FIELD_HINT[f.type]} />}
            </Field>
          );
        })}
      </div>
      {touched ? <CheckPanel check={check} className="mt-5" /> : <p className="mt-5 text-sm text-muted">Type a few answers{examples.length ? ', or choose an example above,' : ''} to see what the form checks. Nothing is saved here.</p>}
    </div>
  );
}
