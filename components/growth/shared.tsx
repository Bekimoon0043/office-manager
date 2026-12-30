import type { ReactNode } from 'react';
import Link from 'next/link';
import type { Approval } from '@/lib/types';
import { MODE } from '@/lib/growth/words';
import { starters } from '@/lib/growth/templates';
import { Action, type ActionProps, type FieldSpec, type Option } from '@/components/action';
import { GateList } from '@/components/decision';
import { LINK } from '@/components/engineering/shared';
import { Badge, Section } from '@/components/ui/display';

export type Pick = Option[];

/** One button that sends one command. `kit` names the set of starting texts from the templates. */
export function Do({ op, kit, ...p }: Omit<ActionProps, 'operation' | 'starters'> & { op: string; kit?: string }) {
  return <Action {...p} operation={op} starters={kit ? starters(kit) : undefined} />;
}

export const rows = (name: string, label: string, columns: NonNullable<FieldSpec['columns']>, o: Partial<FieldSpec> = {}): FieldSpec => ({ name, label, type: 'rows', columns, ...o });
export const many = (name: string, label: string, options: Option[], o: Partial<FieldSpec> = {}): FieldSpec => ({ name, label, type: 'multiselect', options, ...o });
export const lines = (name: string, label: string, o: Partial<FieldSpec> = {}): FieldSpec => ({ name, label, type: 'lines', help: 'One on each line.', ...o });
/** One uploaded file, filed as evidence: with the project when there is one, otherwise with the company records. */
export const file = (target: string, label: string, o: { project?: string | null; required?: boolean; help?: string; cls?: string } = {}): FieldSpec => ({
  name: `${target}_file`, label, type: 'files', required: o.required, help: o.help, register: { target, fixedClass: o.project ? o.cls ?? 'FILE.A36' : 'FILE.C06', project_id: o.project ?? null, single: true },
});

export function ModeBadge({ mode }: { mode: string }) {
  const m = MODE[mode] ?? { label: mode, tone: 'neutral' as const };
  return <Badge tone={m.tone}>{m.label}</Badge>;
}

export const isOpen = (a: Approval | null | undefined): a is Approval => a?.request.state === 'open';
/** The open decision of a record, answered on the record itself. */
export function Decision({ approval, title = 'Decision' }: { approval: Approval | null | undefined; title?: string }) {
  return isOpen(approval) ? <Section title={title} className="mb-5"><GateList approval={approval} /></Section> : null;
}
export function RequestLink({ id, children = 'Open the decision' }: { id: string | null | undefined; children?: ReactNode }) {
  return id ? <Link className={LINK} href={`/approvals/${id}`}>{children}</Link> : null;
}
/** A row of buttons; nothing when no button is there. */
export function Buttons({ children }: { children: ReactNode }) {
  return <span className="mt-2 flex flex-wrap gap-2 empty:hidden print:hidden">{children}</span>;
}
export const ITEM = 'border-b border-rule px-4 py-3 text-sm last:border-b-0';
export const waitsFor = (a: Approval | null | undefined) => (isOpen(a) ? a.gates.filter((g) => g.state === 'pending').map((g) => g.waiting_on ?? g.label).filter(Boolean).join(', ') || 'the people who decide' : null);
