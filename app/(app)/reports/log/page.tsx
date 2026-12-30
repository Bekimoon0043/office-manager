import type { Metadata } from 'next';
import { getMe } from '@/lib/session';
import { createClient } from '@/lib/supabase/server';
import { processOptions } from '@/lib/data';
import { todayInCompanyTz } from '@/lib/format';
import { PageHeader } from '@/components/ui/display';
import { LogForm } from './log-form';

export const metadata: Metadata = { title: 'Daily log' };

export default async function DailyLogPage({ searchParams }: { searchParams: Promise<{ project?: string; process?: string }> }) {
  const sp = await searchParams;
  const me = await getMe();
  const supabase = await createClient();
  const [{ data: projects }, processes, { data: packages }] = await Promise.all([
    supabase.from('projects').select('id, ref, name, stage, pm_id').in('stage', ['pursuit', 'submitted', 'awarded', 'mobilizing', 'executing', 'testing', 'aftercare']).order('updated_at', { ascending: false }).limit(200),
    processOptions(),
    supabase.from('work_packages').select('id, project_id, code, name, unit, measurement, state').eq('state', 'released').order('code'),
  ]);
  return (
    <div>
      <PageHeader back={{ href: '/reports', label: 'Reports' }} title="Daily log">
        <p className="mt-2 max-w-2xl text-sm text-muted">
          Record what was done today. Quantities entered here are reported figures. They count as progress only after a reviewer accepts the work.
        </p>
      </PageHeader>
      <LogForm
        meId={me.person.id}
        today={todayInCompanyTz()}
        projects={(projects ?? []).map((p) => ({ id: p.id as string, label: `${p.ref ?? ''} ${p.name}`.trim(), stage: p.stage as string, mine: p.pm_id === me.person.id }))}
        processes={processes}
        packages={(packages ?? []).map((w) => ({ id: w.id as string, project_id: w.project_id as string, label: `${w.code} ${w.name}`, unit: (w.unit as string | null) ?? '', measurement: w.measurement as string }))}
        initialProject={sp.project ?? ''}
        initialProcess={sp.process ?? ''}
      />
    </div>
  );
}
