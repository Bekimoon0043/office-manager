'use client';

import * as React from 'react';
import { Download } from 'lucide-react';
import { openFile } from '@/lib/actions';
import { fmtBytes } from '@/lib/format';

/** Saves a stored file. The right to it is checked again each time and the link lasts one minute. */
export function FileDownload({ fileId, name, size }: { fileId: string; name: string; size?: number | null }) {
  const [busy, setBusy] = React.useState(false);
  const [error, setError] = React.useState<string | null>(null);

  async function open() {
    setBusy(true);
    setError(null);
    try {
      const r = await openFile(fileId);
      if (r.ok) window.open(r.url, '_blank', 'noopener'); else setError(r.message);
    } catch { setError('The file could not be opened. Check your connection.'); } finally { setBusy(false); }
  }
  return (
    <span className="inline-flex flex-wrap items-center gap-x-3">
      <button type="button" onClick={open} disabled={busy} className="inline-flex min-h-11 items-center gap-1.5 text-left text-sm font-semibold text-brand underline-offset-4 hover:underline">
        <Download className="size-4 shrink-0" aria-hidden="true" />
        <span className="break-all">{busy ? 'Opening…' : name}</span>
        {size ? <span className="num font-normal text-muted">{fmtBytes(size)}</span> : null}
      </button>
      {error ? <span role="alert" className="text-sm font-semibold text-danger">{error}</span> : null}
    </span>
  );
}
