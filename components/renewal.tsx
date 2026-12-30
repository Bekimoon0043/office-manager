import Link from 'next/link';
import type { ReactNode } from 'react';
import { fmtDate, fmtDateTime, todayInCompanyTz } from '@/lib/format';
import { asOptions, CALENDARS, daysText, KINDS, MOVEMENTS, ORIGINAL_CUSTODY, type Eligible, type Original, type RenewalItem, type Source } from '@/lib/renewals';
import { Action, type FieldSpec } from '@/components/action';
import { FileLink } from '@/components/file-link';
import { LINK } from '@/components/engineering/shared';
import { Badge, Empty, RowLink, StateBadge } from '@/components/ui/display';
import { Table, Td, Th, Tr } from '@/components/ui/table';
import { Meters } from '@/components/buying/meters';

export function DocLink({ id, children }: { id: string; children: ReactNode }) {
  return <Link href={`/documents/${id}`} className={LINK}>{children}</Link>;
}

/** The time left in words. Red when the date has passed, amber once preparation is due. */
export function TimeLeft({ days, prepareOn, started }: { days: number | null; prepareOn?: string | null; started?: boolean }) {
  const due = started || (prepareOn ? prepareOn <= new Date().toISOString().slice(0, 10) : false);
  return <Badge tone={days !== null && days < 0 ? 'danger' : due && days !== null ? 'warn' : 'neutral'}>{daysText(days)}</Badge>;
}

/** How much of the validity has passed. Shown only when the paper gives both dates. */
export function TimeMeter({ s }: { s: Source }) {
  if (s.non_expiring || !s.effective_date || !s.expiry_date) return null;
  const DAY = 86_400_000, from = Date.parse(s.effective_date), to = Date.parse(s.expiry_date), today = Date.parse(todayInCompanyTz());
  const whole = Math.round((to - from) / DAY), left = Math.round((to - today) / DAY);
  return <Meters whole={whole} items={[{ label: `Valid from ${fmtDate(s.effective_date)} to ${fmtDate(s.expiry_date)}`, value: whole - left, text: left < 0 ? `Expired ${-left} ${left === -1 ? 'day' : 'days'} ago` : `${left} ${left === 1 ? 'day' : 'days'} left`, tone: left <= s.lead_days ? 'gold' : 'brand' }]} />;
}

export function RenewalRow({ x }: { x: RenewalItem }) {
  const late = x.days_left !== null && x.days_left < 0 && x.state !== 'ended';
  const waiting = x.source_state === 'incomplete' || x.source_state === 'pending' || x.source_state === 'returned';
  return (
    <RowLink
      href={x.case ? `/renewals/cases/${x.case.id}` : `/renewals/${x.id}`}
      emphasis={late || x.uncovered}
      refText={[KINDS[x.kind], x.case?.ref ?? x.ref].join(' · ')}
      title={x.title}
      meta={
        <>
          <span>{x.issuing_office}</span>
          <span>{x.uncovered ? <span className="font-semibold text-danger">Nobody holds this case</span> : <>With {x.case?.processor ?? x.processor}</>}</span>
          {!x.case && x.prepare_on && x.state === 'active' ? <span className="num">Preparation starts {fmtDate(x.prepare_on)}</span> : null}
        </>
      }
      right={
        <>
          {x.case ? <StateBadge kind="renewal_case" state={x.case.state} /> : waiting ? <StateBadge kind="renewal_source" state={x.source_state} /> : <StateBadge kind="renewal" state={x.state} />}
          {x.state !== 'ended' ? <TimeLeft days={x.days_left} prepareOn={x.prepare_on} started={Boolean(x.case)} /> : null}
          {x.deadline ? <span className="num text-muted">{fmtDate(x.deadline)}</span> : null}
        </>
      }
    />
  );
}

/** What is read from the paper. The same fields serve a first entry, a correction and a replacement. */
export function sourceFields(v: Partial<Source> | null, o: { replacement?: boolean; fileRequired?: boolean } = {}): FieldSpec[] {
  const expiring = { showIf: { field: 'non_expiring', equals: false } };
  const lasting = { showIf: { field: 'non_expiring', equals: true } };
  // a replacement is read from the new paper: nothing the verifier compares is copied from the old record
  const need = Boolean(o.replacement);
  return [
    { name: 'source_file', label: o.replacement ? 'New document (scan or photo)' : 'Official source document (scan or photo)', type: 'files', required: o.fileRequired, register: { target: 'document_id', fixedClass: 'FILE.C02', single: true }, help: v?.document && !o.replacement ? `Leave empty to keep ${v.document.ref}.` : undefined },
    { name: 'entity_name', label: 'Name printed on the document', required: need, defaultValue: o.replacement ? '' : v?.entity_name ?? '' },
    { name: 'instrument_no', label: 'Document number', required: need, defaultValue: o.replacement ? '' : v?.instrument_no ?? '' },
    { name: 'scope', label: 'Scope or class', defaultValue: o.replacement ? '' : v?.scope ?? '' },
    { name: 'non_expiring', label: 'This document has no expiry date', type: 'checkbox', defaultValue: v?.non_expiring ?? false },
    { name: 'date_text', label: 'Expiry date exactly as printed', required: need, defaultValue: o.replacement ? '' : v?.date_text ?? '', ...expiring },
    { name: 'source_calendar', label: 'Calendar used on the document', type: 'select', required: true, options: asOptions(CALENDARS), defaultValue: v?.source_calendar ?? 'gregorian', ...expiring },
    { name: 'expiry_date', label: 'Expiry date (Gregorian)', type: 'date', required: need, defaultValue: o.replacement ? '' : v?.expiry_date ?? '', help: 'Convert the printed date yourself. The verifier checks the conversion.', ...expiring },
    { name: 'effective_date', label: 'Effective from', type: 'date', defaultValue: o.replacement ? '' : v?.effective_date ?? '' },
    { name: 'filing_deadline', label: 'Last day to file, if earlier than the expiry', type: 'date', defaultValue: o.replacement ? '' : v?.filing_deadline ?? '', ...expiring },
    { name: 'applicability', label: 'Why it does not expire', type: 'textarea', defaultValue: o.replacement ? '' : v?.applicability ?? '', ...lasting },
    { name: 'next_review_on', label: 'Review again on', type: 'date', defaultValue: o.replacement ? '' : v?.next_review_on ?? '', ...lasting },
    { name: 'lead_days', label: 'Start preparing this many days before', type: 'number', required: true, defaultValue: v?.lead_days ? String(v.lead_days) : '' },
    { name: 'checklist', label: 'Preparation checklist', type: 'textarea', defaultValue: v?.checklist ?? '', help: 'One requirement per line.' },
  ];
}

export function peopleFields(e: Eligible, v?: { processor_id?: string; backup_id?: string | null; verifier_id?: string; escalation_id?: string | null; fee_route?: string | null }): FieldSpec[] {
  return [
    { name: 'processor_id', label: 'Processor', type: 'select', required: true, options: e.processors, defaultValue: v?.processor_id ?? '', help: e.processors.length ? undefined : 'Nobody holds the external processor role yet. Management grants it under Administration.' },
    { name: 'backup_id', label: 'Backup processor', type: 'select', options: e.processors, defaultValue: v?.backup_id ?? '', help: 'Takes the case when the processor is unavailable.' },
    { name: 'verifier_id', label: 'Verifier', type: 'select', required: true, options: e.verifiers, defaultValue: v?.verifier_id ?? '', help: 'Independent of the processor and the backup.' },
    { name: 'escalation_id', label: 'Escalation contact', type: 'person', defaultValue: v?.escalation_id ?? '', help: 'Left empty, problems go to management.' },
    { name: 'fee_route', label: 'How the fee is requested', defaultValue: v?.fee_route ?? '' },
  ];
}

const dateOf = (s: Source) => (s.non_expiring ? `No expiry. Review on ${fmtDate(s.next_review_on)}` : fmtDate(s.expiry_date));

/** One source on its own, or the current record beside its replacement. Differences are named in words. */
export function SourceTable({ current, next }: { current: Source; next?: Source | null }) {
  const rows: Array<[string, (s: Source) => ReactNode]> = [
    ['Name', (s) => s.entity_name], ['Number', (s) => s.instrument_no], ['Scope', (s) => s.scope], ['Effective', (s) => fmtDate(s.effective_date)],
    ['Expiry as printed', (s) => (s.date_text ? `${s.date_text}${s.source_calendar !== 'gregorian' ? ` (${CALENDARS[s.source_calendar]} calendar)` : ''}` : '')],
    ['Expiry', dateOf], ['Last day to file', (s) => fmtDate(s.filing_deadline)], ['Prepare', (s) => `${s.lead_days} days before`],
  ];
  return (
    <Table
      label={next ? 'Current record and replacement' : 'Current record'} stickyFirst={Boolean(next)} minWidth={next ? '34rem' : undefined}
      head={<><Th className="w-36"><span className="sr-only">Field</span></Th><Th>{next ? 'Current record' : 'Value'}</Th>{next ? <Th>Replacement</Th> : null}</>}
    >
      {rows.map(([label, get]) => {
        const a = get(current); const b = next ? get(next) : null;
        if (!a && !b) return null;
        const differs = next && a !== b;
        return (
          <Tr key={label}>
            <th scope="row" className="px-4 py-2.5 align-top font-normal text-muted">{label}</th>
            <Td className="break-words">{a || 'Not stated'}</Td>
            {next ? <Td className={differs ? 'break-words font-semibold' : 'break-words'}>{b || 'Not stated'}{differs ? <span className="mt-1 block"><Badge tone="warn">Different</Badge></span> : null}</Td> : null}
          </Tr>
        );
      })}
      <Tr>
        <th scope="row" className="px-4 py-2.5 align-top font-normal text-muted">Document</th>
        {[current, ...(next ? [next] : [])].map((s) => (
          <Td key={s.id}>
            {s.document ? <><DocLink id={s.document.id}><span className="num">{s.document.ref}</span> {s.document.title}</DocLink>{s.document_revision_id ? <div className="mt-1"><FileLink revisionId={s.document_revision_id} /></div> : null}</> : 'None'}
          </Td>
        ))}
      </Tr>
    </Table>
  );
}

/** Where each paper original is, what may be done with it, and every movement so far. */
export function Originals({ items, readable, empty }: { items: Original[]; readable: Set<string>; empty: string }) {
  if (!items.length) return <Empty>{empty}</Empty>;
  return (
    <ul>
      {items.map((i) => {
        const base = { item_id: i.id };
        const condition: FieldSpec = { name: 'condition', label: 'Condition and page count seen', required: true };
        const receipt: FieldSpec = { name: 'receipt', label: 'Receipt from the office', type: 'files', required: true, register: { target: 'document_id', fixedClass: 'FILE.C02', single: true } };
        return (
          <li key={i.id} id={i.id} className="scroll-mt-20 border-b border-rule px-4 py-4 text-sm">
            <div className="flex flex-wrap items-center gap-2">
              <span className="num text-muted">{i.ref}</span>
              <StateBadge kind="custody" state={i.status} />
              {i.overdue ? <Badge tone="danger">Return overdue</Badge> : null}
            </div>
            <p className="mt-1 font-semibold">{readable.has(i.document_id) ? <DocLink id={i.document_id}>{i.title}</DocLink> : i.title}</p>
            <p className="mt-1 text-muted">
              {i.status === 'in_store' ? `${i.storage_location ?? 'Store'} · kept by ${i.custodian ?? 'nobody named'}`
                : i.status === 'external' ? `With ${i.external_holder}. ${i.holder ?? 'Nobody'} is responsible. ${i.expected_return ? `Return expected ${fmtDateTime(i.expected_return)}` : 'The office keeps it'}`
                : `With ${i.holder ?? 'nobody named'}${i.expected_return ? ` until ${fmtDateTime(i.expected_return)}` : ''}`}
              {` · ${i.originals_count} ${i.originals_count === 1 ? 'original' : 'originals'}${i.page_count ? `, ${i.page_count} pages` : ''}${i.condition ? ` · ${i.condition}` : ''}`}
            </p>
            {i.actions.length ? (
              <div className="mt-2 flex flex-wrap gap-2">
                {i.actions.includes('check_out') ? (
                  <Action label="Check out" operation="custody.move" base={{ ...base, action: 'check_out' }} fields={[
                    { name: 'to_holder_id', label: 'Who takes it', type: 'person', required: true }, { name: 'purpose', label: 'Purpose', required: true },
                    { name: 'expected_return', label: 'Expected return', type: 'datetime', required: true },
                  ]} />
                ) : null}
                {i.actions.includes('transfer') ? (
                  <>
                    <Action label="Hand to an office" operation="custody.move" base={{ ...base, action: 'transfer' }} description="Attach the receipt. You stay responsible for the follow-up." fields={[
                      { name: 'external_party', label: 'Office that receives it', required: true }, receipt,
                      { name: 'kept_permanently', label: 'The office keeps it', type: 'checkbox' },
                      { name: 'expected_return', label: 'Expected return', type: 'datetime', required: true, showIf: { field: 'kept_permanently', equals: false } },
                      { name: 'notes', label: 'Notes', type: 'textarea' },
                    ]} />
                    <Action label="Hand to a colleague" operation="custody.move" base={{ ...base, action: 'transfer' }} fields={[
                      { name: 'to_holder_id', label: 'Who receives it', type: 'person', required: true }, { name: 'purpose', label: 'Purpose', required: true },
                      { name: 'expected_return', label: 'Expected return', type: 'datetime' },
                    ]} />
                  </>
                ) : null}
                {i.actions.includes('return') ? <Action label="Return to store" operation="custody.move" base={{ ...base, action: 'return' }} fields={[condition, { name: 'storage_location', label: 'Storage location', defaultValue: i.storage_location ?? '' }]} /> : null}
                {i.actions.includes('loss') ? <Action label="Report lost" variant="danger" operation="custody.move" base={{ ...base, action: 'loss' }} fields={[{ name: 'notes', label: 'Last known place and what was done to find it', type: 'textarea', required: true }]} /> : null}
              </div>
            ) : null}
            <details className="mt-2">
              <summary className="flex min-h-11 cursor-pointer items-center font-semibold text-brand">Movements ({i.movements.length})</summary>
              <ol className="border-t border-rule">
                {i.movements.map((m) => (
                  <li key={m.id} className="border-b border-rule py-2 last:border-b-0">
                    <span className="font-semibold">{MOVEMENTS[m.action] ?? m.action}</span>{m.to ? ` to ${m.to}` : ''} <span className="num text-muted">· {fmtDateTime(m.at)} · {m.by}</span>
                    {[m.purpose, m.condition, m.notes].filter(Boolean).map((t) => <span key={t} className="block text-muted">{t}</span>)}
                    {m.evidence_document_id && readable.has(m.evidence_document_id) ? <DocLink id={m.evidence_document_id}>Receipt</DocLink> : null}
                  </li>
                ))}
              </ol>
            </details>
          </li>
        );
      })}
    </ul>
  );
}

export function depositFields(options: Array<{ value: string; label: string }>): FieldSpec[] {
  return [
    { name: 'document_id', label: 'Registered record of this original', type: 'select', required: true, options, defaultValue: options.length === 1 ? options[0].value : '' },
    { name: 'storage_location', label: 'Storage location', required: true },
    { name: 'condition', label: 'Condition', required: true },
    { name: 'originals_count', label: 'Number of originals', type: 'number', required: true, defaultValue: '1' },
    { name: 'page_count', label: 'Pages', type: 'number' },
    { name: 'notes', label: 'Notes', type: 'textarea' },
  ];
}

export const originalCustodyOptions = asOptions(ORIGINAL_CUSTODY);
