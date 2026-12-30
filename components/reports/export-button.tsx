'use client';

import * as React from 'react';
import { Download } from 'lucide-react';
import { runCommand } from '@/lib/actions';
import { Button } from '@/components/ui/button';

/** Records the export, then downloads it. The link works for a few minutes and only for this person. */
export function ExportButton({ base, label = 'Export' }: { base: Record<string, unknown>; label?: string }) {
  const [busy, setBusy] = React.useState(false);
  const [error, setError] = React.useState<string | null>(null);
  async function go() {
    setBusy(true); setError(null);
    const r = await runCommand('report.export', base, crypto.randomUUID());
    setBusy(false);
    if (!r.ok) setError(r.message); else window.location.assign(`/reports/export/${r.export_id as string}`);
  }
  return (
    <span className="inline-flex flex-col items-start gap-1">
      <Button type="button" variant="secondary" onClick={go} disabled={busy}><Download aria-hidden="true" className="size-4" />{busy ? 'Preparing' : label}</Button>
      {error ? <span role="alert" className="text-sm text-danger">{error}</span> : null}
    </span>
  );
}
