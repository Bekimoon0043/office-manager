import { headers } from 'next/headers';
import { notFound } from 'next/navigation';
import qrcode from 'qrcode-generator';
import { read } from '@/lib/core/queries';
import type { UnitDetail } from '@/lib/stock';
import { isId } from '@/components/stock/shared';
import { PageHeader } from '@/components/ui/display';
import { PrintButton } from '@/components/stock/print-button';

export const metadata = { title: 'Label' };

/** The code holds an address with a random key and nothing else. Opening it needs a sign-in. */
export default async function LabelPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const d = isId(id) ? await read<UnitDetail | null>('get_stock_unit', { p_id: id }) : null;
  if (!d?.label?.token) notFound();
  const h = await headers();
  const site = process.env.NEXT_PUBLIC_APP_URL ?? `https://${h.get('host')}`;
  const code = qrcode(0, 'M');
  code.addData(`${site.replace(/\/$/, '')}/stock/scan/${d.label.token}`);
  code.make();
  const n = code.getModuleCount();
  let path = '';
  for (let r = 0; r < n; r += 1) for (let c = 0; c < n; c += 1) if (code.isDark(r, c)) path += `M${c + 4} ${r + 4}h1v1h-1z`;
  const u = d.unit;
  return (
    <div>
      <div className="print:hidden"><PageHeader back={{ href: `/stock/units/${u.id}`, label: u.ref }} title="Label" actions={<PrintButton />}><p className="mt-2 text-sm text-muted">Print it at 50 × 25 mm or larger and fix it where it stays readable. A new label stops the old one.</p></PageHeader></div>
      <div className="flex w-[90mm] max-w-full items-center gap-3 border border-black bg-white p-2 text-black">
        <svg viewBox={`0 0 ${n + 8} ${n + 8}`} className="size-[30mm] shrink-0" shapeRendering="crispEdges" role="img" aria-label={`Code for ${u.ref}`}><rect width={n + 8} height={n + 8} fill="#fff" /><path d={path} fill="#000" /></svg>
        <div className="min-w-0"><p className="text-xs font-semibold">LUXURYCON</p><p className="num text-lg leading-tight font-semibold">{u.ref}</p><p className="text-sm leading-tight break-words">{u.item}</p>{u.serial ? <p className="num text-xs break-words">{u.serial}</p> : null}</div>
      </div>
    </div>
  );
}
