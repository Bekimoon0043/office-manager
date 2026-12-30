'use client';

import * as React from 'react';
import { ChevronLeft, ChevronRight, FileX2, Minus, Plus } from 'lucide-react';
import { viewFile } from '@/lib/actions';
import type { StoredFile } from '@/lib/assist';
import { FileDownload } from '@/components/file-download';
import { Button } from '@/components/ui/button';

/** The paper beside its details. The right to open it is checked again for every file. */
export function FileView({ files, page, tall }: { files: StoredFile[]; page?: number | null; tall?: boolean }) {
  const [at, setAt] = React.useState(0);
  const [zoom, setZoom] = React.useState(1);
  const [view, setView] = React.useState<{ id: string; url?: string; error?: string } | null>(null);
  const [loaded, setLoaded] = React.useState<string | null>(null);
  const f = files[at];
  const image = f?.mime?.startsWith('image/') ?? false, pdf = f?.mime === 'application/pdf';
  const id = f && (image || pdf) ? f.id : null;

  React.useEffect(() => {
    if (!id) return;
    let live = true;
    viewFile(id).then((r) => { if (live) setView(r.ok ? { id, url: r.url } : { id, error: r.message }); })
      .catch(() => { if (live) setView({ id, error: 'The file could not be opened. Check your connection.' }); });
    return () => { live = false; };
  }, [id]);

  if (!f) return <p className="px-4 py-3 text-sm text-muted">You cannot open the file of this record.</p>;
  const pane = tall ? 'h-[72dvh]' : 'h-[60dvh] lg:h-[68dvh]';
  const go = (n: number) => { setAt(n); setZoom(1); };
  const shown = view?.id === f.id ? view : null;
  return (
    <div>
      <div className="flex flex-wrap items-center gap-2 border-b border-rule px-4 py-2">
        {files.length > 1 ? <>
          <Button variant="secondary" size="sm" aria-label="Previous file" disabled={at === 0} onClick={() => go(at - 1)}><ChevronLeft aria-hidden="true" /></Button>
          <span className="num text-sm">{at + 1} of {files.length}</span>
          <Button variant="secondary" size="sm" aria-label="Next file" disabled={at === files.length - 1} onClick={() => go(at + 1)}><ChevronRight aria-hidden="true" /></Button>
        </> : null}
        {image ? <>
          <Button variant="secondary" size="sm" aria-label="Smaller" disabled={zoom <= 1} onClick={() => setZoom((z) => Math.max(1, z - 0.5))}><Minus aria-hidden="true" /></Button>
          <span className="num text-sm" aria-live="polite">{Math.round(zoom * 100)}%</span>
          <Button variant="secondary" size="sm" aria-label="Larger" disabled={zoom >= 4} onClick={() => setZoom((z) => Math.min(4, z + 0.5))}><Plus aria-hidden="true" /></Button>
        </> : null}
        <FileDownload key={f.id} fileId={f.id} name={f.name} size={f.size} />
      </div>
      {!id ? <p className="px-4 py-3 text-sm text-muted">This kind of file cannot be shown here. Open it on your device.</p>
        : shown?.error ? (
          <div role="alert" className="flex items-start gap-3 px-4 py-6 text-sm">
            <FileX2 className="mt-px size-5 shrink-0 text-danger" aria-hidden="true" />
            <div><p className="font-semibold text-danger">{shown.error}</p><p className="mt-1 text-muted">Use the file name above to save it to your device, or try again later.</p></div>
          </div>
        ) : (
          <div className={`relative bg-sunken ${image ? 'min-h-60' : ''}`} aria-busy={loaded !== f.id}>
            {loaded !== f.id ? <Paper /> : null}
            {!shown?.url ? <div className={image ? 'h-60' : pane} />
              : image ? <div className={`overflow-auto ${tall ? 'max-h-[78dvh]' : 'max-h-[75dvh]'}`}>
                {/* eslint-disable-next-line @next/next/no-img-element -- a private link that ends after a minute */}
                <img
                  src={shown.url} alt={f.name} onLoad={() => setLoaded(f.id)} onError={() => setView({ id: f.id, error: 'The picture could not be shown.' })}
                  style={{ width: `${zoom * 100}%`, maxWidth: 'none' }} className={`transition-[width] duration-200 ${loaded === f.id ? 'animate-fade-in' : ''}`}
                />
              </div>
                : <iframe key={page ?? 0} title={f.name} onLoad={() => setLoaded(f.id)} src={`${shown.url}${page ? `#page=${page}` : ''}`} className={`relative w-full border-0 ${pane}`} />}
          </div>
        )}
    </div>
  );
}

/** The outline of a page while the file is on its way. It says so, and it does not flicker. */
function Paper() {
  return (
    <div role="status" className="absolute inset-0 overflow-hidden p-6 motion-safe:animate-[fade-in_300ms_linear_200ms_backwards]">
      <span className="sr-only">Opening the file</span>
      <div aria-hidden="true" className="mx-auto max-w-sm space-y-3 rounded-sm bg-paper p-6 shadow-card">
        <div className="h-3 w-1/3 rounded-full bg-sunken" />
        {['w-full', 'w-11/12', 'w-full', 'w-3/4'].map((w, i) => <div key={i} className={`h-2 rounded-full bg-sunken ${w}`} />)}
        <p className="pt-2 text-center text-sm text-muted">Opening the file</p>
      </div>
    </div>
  );
}
