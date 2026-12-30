import { read } from '@/lib/session';
import type { Blocker, Can, Impact } from '@/lib/engineering';
import { Action, type Option } from '@/components/action';
import { Empty, Row, Section } from '@/components/ui/display';
import { Blockers, Impacts, note, pick } from './shared';

export type DocumentBasis = { blockers: Blocker[]; impacts: Impact[]; can: Can; checkers: Option[]; links: Array<{ id: string; kind: string; used: string | null }>; options: Array<Option & { kind: string }> };
export const documentBasis = (id: string) => read<DocumentBasis | null>('get_document_basis', { p_document: id });

const KINDS: Record<string, string> = { input: 'Design value', rfi: 'Question', submittal: 'Model', requirement: 'Requirement', document: 'Document' };

/** What this drawing, calculation or method relies on, and what holds its release. */
export function BasisSection({ id, basis: b, ownerId }: { id: string; basis: DocumentBasis; ownerId: string }) {
  const kinds = Object.keys(KINDS).filter((k) => b.options.some((o) => o.kind === k));
  return (
    <>
      {b.impacts.length ? <Section title="Effects of changes" count={b.impacts.length} className="mb-4"><Impacts items={b.impacts} can={b.can} /></Section> : null}
      <Section title="What it relies on" count={b.links.length} className="mb-4">
        {b.blockers.length ? <><Row className="font-semibold text-danger">It cannot be released for work yet</Row><Blockers items={b.blockers} /></> : null}
        {b.links.length ? b.links.map((l) => (
          <Row key={l.id} className="flex flex-wrap items-center gap-2"><span className="min-w-0 flex-1"><span className="text-muted">{KINDS[l.kind]}</span> {l.used}</span>
            {(b.can.manager || b.can.checker) && ownerId !== b.can.me ? <Action label="Remove" size="sm" variant="quiet" operation="design.unlink" base={{ link_id: l.id }} fields={[note('Reason', true, 'reason')]} /> : null}</Row>
        )) : <Empty>Nothing is linked. Link the values, questions and models it uses, so a change to them reaches this document.</Empty>}
        {b.can.member ? (
          <div className="flex flex-wrap gap-2 px-4 py-3">
            {kinds.map((k) => <Action key={k} label={`Link a ${KINDS[k].toLowerCase()}`} size="sm" operation="design.link" base={{ document_id: id, target_kind: k }} fields={[pick('target_id', KINDS[k], b.options.filter((o) => o.kind === k), { required: true })]} />)}
            <Action label="List affected work" size="sm" operation="impact.add" base={{ cause_kind: 'document', cause_id: id }} description="Use it when a change to this document touches other work." fields={[{ name: 'label', label: 'What is touched', required: true }]} />
          </div>
        ) : null}
      </Section>
    </>
  );
}
