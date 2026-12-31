import Link from 'next/link';
import type { Metadata } from 'next';
import { getMe } from '@/lib/session';
import { read } from '@/lib/core/queries';
import { projectOptions } from '@/lib/data';
import { fmtDateTime } from '@/lib/format';
import { BASIS_LABELS } from '@/lib/labels';
import { Action, type FieldSpec } from '@/components/action';
import { Badge, Empty, Notice, PageHeader, Row, RowLink, Section, Split } from '@/components/ui/display';

export const metadata: Metadata = { title: 'Who decides' };

type Holder = { holder_id: string | null; name: string | null; basis: string | null; status: string; original: string | null } | null;
type Overview = {
  company: { tec: Holder; fin: Holder };
  project_pairs: Array<{ project_id: string; ref: string; name: string; tec: string | null; fin: string | null }>;
  changes: Array<{
    id: string; ref: string; mode: string; state: string; authority: string | null; reason: string; starts_at: string; ends_at: string | null;
    project: string | null; tec_holder: string | null; fin_holder: string | null; holder: string | null; covered: string | null;
    proposed_by: string | null; created_at: string; request_id: string | null;
  }> | null;
  held: Array<{ gate_id: string; request_id: string; ref: string; title: string; requirement: string; state: string; hold_reason: string | null; candidates: string | null }> | null;
  can_change: boolean;
};

const MODE: Record<string, string> = {
  company_pair: 'Company routing', project_pair: 'One project', transaction: 'One decision', temporary_cover: 'Temporary cover', revoke: 'Revoke',
};
const STATE_TONE: Record<string, 'ok' | 'warn' | 'neutral' | 'danger' | 'info'> = { proposed: 'warn', confirmed: 'info', active: 'ok', expired: 'neutral', revoked: 'neutral', refused: 'danger', cancelled: 'neutral' };
const TWO_MANAGERS = 'You propose and the other manager confirms. Nothing changes until both have confirmed. Waiting decisions then move to the new holder, and both people are told.';

function HolderCard({ title, h }: { title: string; h: Holder }) {
  const ok = h && h.status === 'ok' && h.name;
  return (
    <div className="px-4 py-4">
      <p className="text-sm text-muted">{title}</p>
      {ok ? (
        <>
          <p className="text-xl leading-tight font-semibold">{h.name}</p>
          <p className="text-sm text-muted">{BASIS_LABELS[h.basis ?? ''] ?? h.basis}{h.original && h.original !== h.name ? `, acting for ${h.original}` : ''}</p>
        </>
      ) : <p className="text-lg font-semibold text-danger">{h?.status === 'conflict' ? 'Conflicting assignments' : 'No eligible holder'}</p>}
    </div>
  );
}

export default async function RoutingPage() {
  await getMe();
  const [o, projects] = await Promise.all([read<Overview>('routing_overview'), projectOptions()]);
  const tec = o.company.tec; const fin = o.company.fin;
  const until: FieldSpec = { name: 'ends_at', label: 'Ends (leave empty for no end date)', type: 'datetime' };
  const reason: FieldSpec = { name: 'reason', label: 'Reason', type: 'textarea', required: true };
  const active = (o.changes ?? []).filter((c) => ['confirmed', 'active'].includes(c.state) && c.mode !== 'revoke');

  return (
    <>
      <div>
        <PageHeader title="Who decides">
          <p className="mt-2 max-w-2xl text-sm text-muted">
            Technical and financial decisions are routed to one named person each. The two are always different people, and nobody decides their own request.
          </p>
        </PageHeader>
        {!tec || tec.status !== 'ok' || !fin || fin.status !== 'ok' ? (
          <Notice tone="danger" title="A decision role has no eligible holder">Decisions that need it are waiting. Management must assign a holder below.</Notice>
        ) : null}
      </div>

      <Split side={
      <Section title="Projects with their own routing" count={o.project_pairs.length}>
        {o.project_pairs.length === 0 ? <Empty>Every project uses the company routing.</Empty> : o.project_pairs.map((p) => (
          <RowLink key={p.project_id} href={`/projects/${p.project_id}`} refText={p.ref} title={p.name} meta={<><span>Technical: {p.tec ?? 'no holder'}</span><span>Financial: {p.fin ?? 'no holder'}</span></>} />
        ))}
      </Section>
      }>
      <Section title="Company routing today">
        <div className="grid divide-y divide-rule border-b border-rule sm:grid-cols-2 sm:divide-x sm:divide-y-0">
          <HolderCard title="Technical authority (TEC)" h={tec} />
          <HolderCard title="Financial authority (FIN)" h={fin} />
        </div>
        {o.can_change ? (
          <div className="flex flex-wrap gap-2 px-4 py-3">
            {tec?.holder_id && fin?.holder_id ? (
              <Action
                label="Swap the two roles" operation="routing.propose" variant="primary" redirectTo="/approvals/{request_id}"
                base={{ mode: 'company_pair', tec_holder_id: fin.holder_id, fin_holder_id: tec.holder_id }}
                title="Swap technical and financial authority"
                description={`${fin.name} becomes technical authority and ${tec.name} becomes financial authority, company-wide. ${TWO_MANAGERS}`}
                fields={[reason, until]}
              />
            ) : null}
            <Action
              label="Change company routing" operation="routing.propose" redirectTo="/approvals/{request_id}" base={{ mode: 'company_pair' }}
              description={TWO_MANAGERS}
              fields={[
                { name: 'tec_holder_id', label: 'Technical authority', type: 'person', required: true, defaultValue: tec?.holder_id ?? '' },
                { name: 'fin_holder_id', label: 'Financial authority', type: 'person', required: true, defaultValue: fin?.holder_id ?? '' },
                reason, until,
              ]}
            />
            <Action
              label="Set routing for one project" operation="routing.propose" redirectTo="/approvals/{request_id}" base={{ mode: 'project_pair' }}
              description={`Only this project changes. Every other project keeps the company routing. ${TWO_MANAGERS}`}
              fields={[
                { name: 'project_id', label: 'Project', type: 'select', required: true, options: projects },
                { name: 'tec_holder_id', label: 'Technical authority', type: 'person', required: true },
                { name: 'fin_holder_id', label: 'Financial authority', type: 'person', required: true },
                reason, until,
              ]}
            />
            <Action
              label="Temporary cover" operation="routing.propose" redirectTo="/approvals/{request_id}" base={{ mode: 'temporary_cover' }}
              description={`One person acts for an absent holder until the end time. Cover cannot be passed on. ${TWO_MANAGERS}`}
              fields={[
                { name: 'authority', label: 'Role covered', type: 'select', required: true, options: [{ value: 'TEC', label: 'Technical authority' }, { value: 'FIN', label: 'Financial authority' }] },
                { name: 'covered_person_id', label: 'Person who is away', type: 'person', required: true },
                { name: 'holder_id', label: 'Person who covers', type: 'person', required: true },
                { name: 'ends_at', label: 'Cover ends', type: 'datetime', required: true },
                reason,
              ]}
            />
          </div>
        ) : null}
      </Section>

      {o.held ? (
        <Section title="Technical and financial decisions waiting" count={o.held.length}>
          {o.held.length === 0 ? <Empty>No technical or financial decision is waiting.</Empty> : (
            <ul>
              {o.held.map((g) => (
                <Row as="li" key={g.gate_id} className="flex flex-wrap items-start gap-3">
                  <div className="min-w-48 flex-1">
                    <Link href={`/approvals/${g.request_id}`} className="font-semibold underline-offset-4 hover:underline">{g.title}</Link>
                    <p className="text-muted"><span className="num">{g.ref}</span> · {g.requirement === 'TEC' ? 'Technical' : 'Financial'} decision · {g.candidates ? `with ${g.candidates}` : <span className="font-semibold text-danger">nobody can decide</span>}</p>
                    {g.hold_reason ? <p className="font-semibold text-danger">{g.hold_reason}</p> : null}
                  </div>
                  {g.state === 'held' ? <Badge tone="danger">Held</Badge> : null}
                  <Action
                    label="Assign alternate" operation="routing.propose" size="sm" redirectTo="/approvals/{request_id}" base={{ mode: 'transaction', gate_id: g.gate_id }}
                    title="Alternate approver for this one decision"
                    description={`For this decision only. The alternate must not have acted on the same matter. ${TWO_MANAGERS}`}
                    fields={[{ name: 'holder_id', label: 'Alternate approver', type: 'person', required: true }, reason]}
                  />
                </Row>
              ))}
            </ul>
          )}
        </Section>
      ) : null}

      {o.changes ? (
        <Section title="Routing changes" count={o.changes.length}>
          {o.changes.length === 0 ? <Empty>No routing change has been proposed. The seeded company routing applies.</Empty> : (
            <ul>
              {o.changes.map((c) => (
                <Row as="li" key={c.id} className="flex flex-wrap items-start gap-3">
                  <div className="min-w-48 flex-1">
                    <p className="font-semibold">
                      {MODE[c.mode] ?? c.mode}
                      {c.project ? `: ${c.project}` : ''}
                      {c.mode === 'company_pair' || c.mode === 'project_pair' ? ` · technical ${c.tec_holder}, financial ${c.fin_holder}` : ''}
                      {c.mode === 'temporary_cover' ? ` · ${c.holder} covers ${c.covered} (${c.authority})` : ''}
                      {c.mode === 'transaction' ? ` · ${c.holder} decides (${c.authority})` : ''}
                    </p>
                    <p className="text-muted"><span className="num">{c.ref}</span> · proposed by {c.proposed_by} · <span className="num">{fmtDateTime(c.starts_at)}{c.ends_at ? ` to ${fmtDateTime(c.ends_at)}` : ''}</span></p>
                    <p className="whitespace-pre-wrap">{c.reason}</p>
                    {c.request_id ? <Link href={`/approvals/${c.request_id}`} className="font-semibold text-brand underline-offset-4 hover:underline">Confirmations</Link> : null}
                  </div>
                  <Badge tone={STATE_TONE[c.state] ?? 'neutral'}>{c.state[0].toUpperCase() + c.state.slice(1)}</Badge>
                  {o.can_change && active.some((a) => a.id === c.id) ? (
                    <Action label="Revoke" operation="routing.propose" size="sm" redirectTo="/approvals/{request_id}" base={{ mode: 'revoke', target_change_id: c.id }} description={`Routing returns to what applied before this change. ${TWO_MANAGERS}`} fields={[reason]} />
                  ) : null}
                </Row>
              ))}
            </ul>
          )}
        </Section>
      ) : null}
      </Split>
    </>
  );
}
