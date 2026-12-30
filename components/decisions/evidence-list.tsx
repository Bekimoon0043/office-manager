import type { EvidenceDoc } from '@/lib/types';
import { EvidencePreview } from '@/components/evidence';

/** The papers of a delivery. Each opens beside the record. */
export function EvidenceChips({ docs }: { docs: EvidenceDoc[] }) {
  return (
    <ul aria-label="Evidence" className="flex flex-wrap gap-2">
      {docs.map((e) => (
        <li key={e.revision_id} className="max-w-full min-w-0">
          <EvidencePreview revisionId={e.revision_id} title={`${e.ref} ${e.title}`} label={`${e.ref} ${e.title}${e.label ? ` (${e.label})` : ''}`} className="rounded-sm bg-paper px-3 ring-1 ring-rule transition-shadow duration-150 hover:no-underline hover:shadow-raised" />
        </li>
      ))}
    </ul>
  );
}
