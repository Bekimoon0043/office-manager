import type { Metadata } from 'next';
import { readableDocuments } from '@/lib/data';
import { createClient } from '@/lib/supabase/server';
import { getMe, hasRole } from '@/lib/session';
import { read } from '@/lib/core/queries';
import type { Original } from '@/lib/renewals';
import { Action } from '@/components/action';
import { depositFields, Originals } from '@/components/renewal';
import { PageHeader, Section, StatTiles } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Originals' };

export default async function CustodyPage() {
  const me = await getMe();
  const items = await read<Original[]>('custody_register');
  const mayDeposit = hasRole(me, 'DOC') || hasRole(me, 'PROC') || me.is_mgt;
  const supabase = await createClient();
  const { data: docs } = mayDeposit
    ? await supabase.from('documents').select('id, ref, title').eq('status', 'active').not('current_revision_id', 'is', null).order('created_at', { ascending: false }).limit(200)
    : { data: [] };
  const readable = await readableDocuments(items.flatMap((i) => [i.document_id, ...i.movements.map((m) => m.evidence_document_id)]));
  const out = items.filter((i) => i.status !== 'in_store');
  const stored = items.filter((i) => i.status === 'in_store');
  return (
    <>
      <div>
        <PageHeader title="Originals" actions={mayDeposit ? (
          <Action label="Deposit an original" variant="primary" operation="custody.deposit" description="The scan must be registered under Documents first."
            fields={depositFields((docs ?? []).map((x) => ({ value: x.id as string, label: `${x.ref} ${x.title}` })))} />
        ) : undefined}>
          <p className="mt-2 max-w-2xl text-sm text-muted">Where each signed or stamped paper original is, and who is responsible for it.</p>
        </PageHeader>
      </div>
      <StatTiles items={[
        { label: 'Return overdue', value: out.filter((i) => i.overdue).length, tone: out.some((i) => i.overdue) ? 'danger' : undefined, href: '#out' },
        { label: 'Out of store', value: out.length, href: '#out' }, { label: 'In store', value: stored.length, href: '#stored' },
      ]} />
      <Section id="out" title="Out of store" count={out.length} className="mb-6"><Originals items={out} readable={readable} empty="Every original you can see is in store." /></Section>
      <Section id="stored" title="In store" count={stored.length}><Originals items={stored} readable={readable} empty="No originals are in store." /></Section>
    </>
  );
}
