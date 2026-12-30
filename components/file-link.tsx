import { fmtBytes } from '@/lib/format';
import { Eye } from 'lucide-react';
import { EvidencePreview } from '@/components/evidence';
import { canPreview, kindOf } from '@/components/file-kind';
import { FileDownload } from '@/components/file-download';

/**
 * Opens a stored file: papers and pictures beside the record, anything else on the device.
 * Entitlement is rechecked by the server on every open. Pass fileId for a known file, or
 * revisionId to list the files of a revision on demand.
 */
export function FileLink({ fileId, name = 'File', size, mime, revisionId, title }: { fileId?: string; name?: string; size?: number | null; mime?: string | null; revisionId?: string; title?: string }) {
  if (!fileId) return revisionId ? <EvidencePreview revisionId={revisionId} title={title ?? 'Files of this record'} label="Show files" /> : null;
  const kind = mime ?? kindOf(name);
  if (!canPreview(kind)) return <FileDownload fileId={fileId} name={name} size={size} />;
  return (
    <EvidencePreview file={{ id: fileId, name, size: size ?? null, mime: kind }} title={title ?? name}>
      <Eye className="size-4 shrink-0" aria-hidden="true" /><span className="break-all">{name}</span>
      {size ? <span className="num font-normal text-muted">{fmtBytes(size)}</span> : null}
    </EvidencePreview>
  );
}
