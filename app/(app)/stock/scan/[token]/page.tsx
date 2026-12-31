import Link from 'next/link';
import { redirect } from 'next/navigation';
import { fmtDate } from '@/lib/format';
import { read } from '@/lib/core/queries';
import { Notice, PageHeader } from '@/components/ui/display';
import { Button } from '@/components/ui/button';

export const metadata = { title: 'Scanned label' };

/** A scan only finds the record. It never moves or changes anything. */
export default async function ScanPage({ params }: { params: Promise<{ token: string }> }) {
  const { token } = await params;
  const r = await read<{ state: 'current' | 'replaced' | 'unknown'; id?: string; ref?: string; retired_at?: string } | null>('scan_stock', { p_token: token.slice(0, 200) });
  if (r?.state === 'current') redirect(`/stock/units/${r.id}`);
  return (
    <div>
      <PageHeader title={r?.state === 'replaced' ? 'This label was replaced' : 'This label is not known'} />
      <Notice tone="danger" title={r?.state === 'replaced' ? `It was used for ${r.ref} until ${fmtDate(r.retired_at)}` : 'No unit has this code'}>Remove the label and hand the item to the custodian. Do not use it until it has been identified.</Notice>
      <Button asChild variant="primary"><Link href="/stock?view=items">Find the item by name</Link></Button>
    </div>
  );
}
