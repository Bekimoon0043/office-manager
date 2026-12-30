'use client';

import * as React from 'react';
import type { ReadField, StoredFile } from '@/lib/assist';
import { FileView } from '@/components/assist/file-view';
import { Section } from '@/components/ui/display';
import { ReadingForm } from '@/components/assist/reading-form';

/** The paper on one side, its details on the other. On a phone the paper comes first. */
export function ReadingDesk({ jobId, files, fields, canEdit }: { jobId: string; files: StoredFile[]; fields: ReadField[]; canEdit: boolean }) {
  const [page, setPage] = React.useState<number | null>(null);
  return (
    <div className="mb-5 grid items-start gap-5 lg:grid-cols-2 2xl:grid-cols-[minmax(0,1.25fr)_minmax(0,1fr)]">
      <Section title="The document" className="min-w-0 lg:sticky lg:top-20"><FileView files={files} page={page} /></Section>
      <Section id="details" title="Details" className="min-w-0"><ReadingForm jobId={jobId} fields={fields} canEdit={canEdit} onPage={files[0]?.mime === 'application/pdf' ? setPage : undefined} /></Section>
    </div>
  );
}
