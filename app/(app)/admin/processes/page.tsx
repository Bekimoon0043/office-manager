import type { Metadata } from 'next';
import { redirect } from 'next/navigation';
import { getMe } from '@/lib/session';
import { peopleNames } from '@/lib/data';
import { createClient } from '@/lib/supabase/server';
import { Action, type FieldSpec } from '@/components/action';
import { Badge, Empty, PageHeader, Section } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Company processes' };

export default async function ProcessesPage() {
  const me = await getMe();
  if (!(me.is_mgt || me.is_it || me.is_aud)) redirect('/');
  const supabase = await createClient();
  const names = await peopleNames();
  const { data } = await supabase.from('processes').select('id, code, name, description, owner_id, backup_id, division_id, is_active, report_mode').order('code');
  const fields = (p?: { code: string; name: string; description: string | null; owner_id: string | null; backup_id: string | null; division_id: string | null }): FieldSpec[] => [
    { name: 'code', label: 'Code', required: true, defaultValue: p?.code ?? '' },
    { name: 'name', label: 'Name', required: true, defaultValue: p?.name ?? '' },
    { name: 'description', label: 'What it covers', type: 'textarea', defaultValue: p?.description ?? '' },
    { name: 'owner_id', label: 'Owner', type: 'person', defaultValue: p?.owner_id ?? '', help: 'Accountable for the work queue and the daily report.' },
    { name: 'backup_id', label: 'Backup', type: 'person', defaultValue: p?.backup_id ?? '', help: 'Acts when the owner is away. A different person.' },
    { name: 'division_id', label: 'Division', type: 'division', defaultValue: p?.division_id ?? '' },
    { name: 'reason', label: 'Reason for the change', type: 'textarea' },
  ];
  return (
    <>
      <div>
        <PageHeader back={{ href: '/admin', label: 'Administration' }} title="Company processes" actions={me.is_mgt ? <Action label="Add process" operation="process.save" variant="secondary" fields={fields()} /> : undefined}>
          <p className="mt-2 max-w-2xl text-sm text-muted">Administration is done by the existing team. Each process has one named owner and one backup, so its work is never without an owner.</p>
        </PageHeader>
      </div>
      <Section count={data?.length ?? 0} title="Processes">
        {(data ?? []).length === 0 ? <Empty>No processes are defined.</Empty> : (
          <ul>
            {(data ?? []).map((p) => (
              <li key={p.id as string} className="flex flex-wrap items-start gap-3 border-b border-rule px-4 py-3">
                <div className="min-w-0 flex-1">
                  <p className="font-semibold"><span className="num font-normal text-muted">{p.code}</span> {p.name}</p>
                  {p.description ? <p className="text-sm text-muted">{p.description}</p> : null}
                  <p className="text-sm">
                    Owner: {p.owner_id ? names.get(p.owner_id as string) ?? 'assigned' : <span className="font-semibold text-danger">none</span>} · Backup: {p.backup_id ? names.get(p.backup_id as string) ?? 'assigned' : <span className="text-warn">none</span>}
                  </p>
                </div>
                <p className="text-sm text-muted">{p.report_mode === 'cases' ? 'One daily report for each case' : 'One daily report for the process'}</p>
                {me.is_mgt ? <Action label="Daily report" operation="process.report_mode" base={{ process_id: p.id }} size="sm" title={`Daily report of ${p.name}`} fields={[{ name: 'report_mode', label: 'Produce', type: 'select', required: true, defaultValue: p.report_mode as string, options: [{ value: 'whole', label: 'One report that lists all cases' }, { value: 'cases', label: 'One report for each open case' }] }, { name: 'reason', label: 'Reason for the change', type: 'textarea' }]} /> : null}
                {!p.owner_id ? <Badge tone="danger">No owner</Badge> : null}
                {me.is_mgt ? <Action label="Edit" operation="process.save" base={{ process_id: p.id }} size="sm" title={`Edit ${p.name}`} fields={fields(p as never)} /> : null}
              </li>
            ))}
          </ul>
        )}
      </Section>
    </>
  );
}
