'use client';

import * as React from 'react';
import { Eye } from 'lucide-react';
import type { StoredFile } from '@/lib/assist';
import { browserClient } from '@/lib/supabase/client';
import { Panel } from '@/components/ui/panel';
import { FileView } from '@/components/file-view';
import { kindOf } from '@/components/file-kind';
import { cn } from '@/lib/utils';

type FileRow = { id: string; original_filename: string; size_bytes: number | null; mime_type: string | null };

/** The files of a revision this reader may open. */
async function filesOf(revisionId: string): Promise<StoredFile[] | null> {
  const supabase = await browserClient().catch(() => null);
  if (!supabase) return null;
  const { data, error } = await supabase.from('document_files').select('id, original_filename, size_bytes, mime_type').eq('revision_id', revisionId).eq('state', 'registered').order('file_index');
  if (error) return null;
  return ((data ?? []) as FileRow[]).map((f) => ({ id: f.id, name: f.original_filename, size: f.size_bytes, mime: f.mime_type ?? kindOf(f.original_filename) }));
}

/**
 * Evidence beside the record. Give one file, or a revision whose files are listed when it is
 * opened. The server checks the right to every file again, and saving it stays possible.
 */
export function EvidencePreview({ file, revisionId, title, label = 'Show evidence', className, children }: {
  file?: StoredFile; revisionId?: string;
  /** what the paper is: its reference and name */
  title: string;
  label?: string; className?: string;
  /** replaces the icon and label inside the button */
  children?: React.ReactNode;
}) {
  const [open, setOpen] = React.useState(false);
  const [files, setFiles] = React.useState<StoredFile[] | 'failed' | null>(file ? [file] : null);

  function change(o: boolean) {
    setOpen(o);
    if (o && revisionId && !Array.isArray(files)) {
      setFiles(null);
      filesOf(revisionId).then((f) => setFiles(f ?? 'failed')).catch(() => setFiles('failed'));
    }
  }
  return (
    <Panel
      open={open} onOpenChange={change} title={title} wide
      trigger={<button type="button" className={cn('inline-flex min-h-11 items-center gap-1.5 text-left text-sm font-semibold text-brand underline-offset-4 hover:underline', className)}>{children ?? <><Eye className="size-4 shrink-0" aria-hidden="true" />{label}</>}</button>}
    >
      {files === 'failed' ? <p role="alert" className="px-4 py-6 text-sm font-semibold text-danger sm:px-6">The files could not be listed. Close this and try again.</p>
        : files === null ? <p role="status" className="px-4 py-6 text-sm text-muted sm:px-6">Finding the files</p>
          : files.length === 0 ? <p className="px-4 py-6 text-sm text-muted sm:px-6">This record has no file you can open.</p>
            : <FileView files={files} tall />}
    </Panel>
  );
}
