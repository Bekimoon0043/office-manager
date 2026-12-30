import type { Metadata } from 'next';
import { redirect } from 'next/navigation';
import { getMe } from '@/lib/session';
import { peopleNames } from '@/lib/data';
import { createClient } from '@/lib/supabase/server';
import { fmtDateTime } from '@/lib/format';
import { Badge, Empty, PageHeader, Section } from '@/components/ui/display';
import { choicesOf, inWords, plain } from '@/lib/policies';
import { PolicyChange } from './policy-change';

export const metadata: Metadata = { title: 'Policy settings' };

export default async function PoliciesPage() {
  const me = await getMe();
  if (!(me.is_mgt || me.is_it || me.is_aud)) redirect('/');
  const supabase = await createClient();
  const names = await peopleNames();
  const { data } = await supabase.from('policy_settings').select('key, value, description, status, source_ref, version, updated_by, updated_at').order('key');
  const rows = data ?? [];
  const all = rows.map((r) => String(r.description));
  const said = (r: (typeof rows)[number]) => plain(String(r.key), String(r.description), all);
  const change = (r: (typeof rows)[number]) => (me.is_mgt || me.is_it ? <PolicyChange settingKey={String(r.key)} value={r.value} title={said(r).title} note={said(r).note} choices={choicesOf(String(r.description))} /> : null);
  const open = rows.filter((r) => r.status === 'open');
  return (
    // the codes are for checks and audits; most readers need only what a setting does
    <div className="group">
      <div>
        <PageHeader back={{ href: '/admin', label: 'Administration' }} title="Policy settings">
          <p className="mt-2 max-w-2xl text-sm text-muted">
            Values the platform works with. A change is proposed by one manager and confirmed by the other. Items marked “Not decided” are questions the specification leaves to management: the platform holds the affected step instead of guessing.
          </p>
          <label className="mt-1 flex min-h-11 w-fit cursor-pointer items-center gap-2 text-sm text-muted print:hidden"><input type="checkbox" className="codes" />Show codes</label>
        </PageHeader>
      </div>
      {open.length ? (
        <Section title="Not decided" count={open.length} className="mb-5">
          <ul>
            {open.map((r) => (
              <li key={r.key as string} className="flex flex-wrap items-center gap-x-3 gap-y-2 border-b border-rule px-4 py-3 text-sm">
                <div className="min-w-0 grow basis-full sm:basis-80">
                  <p className="font-semibold">{said(r).title}</p>
                  {said(r).note ? <p className="text-muted">{said(r).note}</p> : null}
                  <Codes>{r.key}{r.source_ref ? ` · ${r.source_ref}` : ''}</Codes>
                </div>
                <Badge tone="warn">Not decided</Badge>
                {change(r)}
              </li>
            ))}
          </ul>
        </Section>
      ) : null}
      <Section title="Settings" count={rows.length - open.length}>
        {rows.length === 0 ? <Empty>No settings are loaded.</Empty> : (
          <ul>
            {rows.filter((r) => r.status !== 'open').map((r) => (
              <li key={r.key as string} className="flex flex-wrap items-center gap-x-3 gap-y-2 border-b border-rule px-4 py-3 text-sm">
                <div className="min-w-0 grow basis-full sm:basis-80">
                  <p className="font-semibold">{said(r).title}</p>
                  {said(r).note ? <p className="text-muted">{said(r).note}</p> : null}
                  <Codes>{r.key}{r.source_ref ? ` · ${r.source_ref}` : ''} · {JSON.stringify(r.value)}</Codes>
                  {r.updated_by ? <p className="num text-muted">Version {r.version}{` · ${names.get(r.updated_by as string) ?? ''} ${fmtDateTime(r.updated_at as string)}`}</p> : null}
                </div>
                <span className="num max-w-full min-w-0 break-words font-semibold sm:max-w-72">{inWords(r.value, String(r.description))}</span>
                {r.status === 'proposed' ? <Badge tone="warn">Proposed default</Badge> : null}
                {change(r)}
              </li>
            ))}
          </ul>
        )}
      </Section>
    </div>
  );
}

const Codes = ({ children }: { children: React.ReactNode }) => <p className="num hidden break-words text-muted group-has-[.codes:checked]:block">{children}</p>;
