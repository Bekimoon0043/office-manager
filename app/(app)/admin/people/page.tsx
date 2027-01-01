import type { Metadata } from 'next';
import { redirect } from 'next/navigation';
import { getMe } from '@/lib/session';
import { read } from '@/lib/core/queries';
import { processOptions, projectOptions } from '@/lib/data';
import { fmtDate } from '@/lib/format';
import { ROLE_NAMES } from '@/lib/labels';
import { Action, type FieldSpec, type Option } from '@/components/action';
import { Badge, Empty, PageHeader, Section } from '@/components/ui/display';
import { ChangeEmail, LoginLink, RemoveTwoStep } from './login-link';

export const metadata: Metadata = { title: 'People' };

type Person = {
  id: string; employee_ref: string | null; name: string; email: string | null; phone: string | null; job_title: string | null; status: string;
  division_id: string | null; division: string | null; has_login: boolean; open_tasks: number;
  roles: Array<{ id: string; role: string; scope_type: string; division: string | null; project: string | null; process: string | null; valid_until: string | null }>;
};
const GRANTABLE = ['LEAD', 'PM', 'ENG', 'REV', 'ACC', 'BUY', 'PROC', 'STORE', 'HOLD', 'DOC', 'SIGN', 'IT', 'DEV', 'AUD', 'MGT'];
/** Roles that control the company or the platform. Another manager approves them (op_person_add). */
const CONTROL = ['MGT', 'IT', 'SIGN', 'AUD'];

export default async function PeoplePage({ searchParams }: { searchParams: Promise<{ added?: string }> }) {
  const me = await getMe();
  if (!(me.is_mgt || me.is_it)) redirect('/admin');
  const [people, projects, processes] = await Promise.all([read<Person[]>('admin_people'), projectOptions(), processOptions()]);
  const { added } = await searchParams;
  const fresh = people.find((p) => p.id === added && !p.has_login && p.status === 'active');
  const roleOptions: Option[] = GRANTABLE.map((r) => ({ value: r, label: `${r} · ${ROLE_NAMES[r] ?? r}` }));
  const personFields = (p?: Person): FieldSpec[] => [
    { name: 'full_name', label: 'Full name', required: true, defaultValue: p?.name ?? '' },
    ...(p?.has_login || !me.is_mgt ? [] : [{ name: 'email', label: 'Email (sign-in name)', defaultValue: p?.email ?? '' } satisfies FieldSpec]),
    { name: 'phone', label: 'Phone', defaultValue: p?.phone ?? '' },
    { name: 'job_title', label: 'Job title', defaultValue: p?.job_title ?? '' },
    { name: 'primary_division_id', label: 'Division', type: 'division', defaultValue: p?.division_id ?? '' },
    ...(me.is_mgt ? [{ name: 'employee_ref', label: 'Employee reference', defaultValue: p?.employee_ref ?? '', help: 'Leave empty to allocate the next number.' } satisfies FieldSpec] : []),
  ];
  const roleChoices: Option[] = [{ value: 'EMP', label: 'Employee · normal access' }, ...roleOptions.filter((r) => !CONTROL.includes(r.value)), ...(me.is_mgt ? roleOptions.filter((r) => CONTROL.includes(r.value)).map((r) => ({ ...r, label: `${r.label} (another manager approves)` })) : [])];
  const mandateField: FieldSpec[] = me.is_mgt ? [{ name: 'mandate_ref', label: 'Mandate reference and limits', help: 'Required for a signatory (SIGN).', showIf: { field: 'role_code', equals: 'SIGN' } }] : [];
  // the operator leaves these accounts to management; the database refuses it as well
  const mayManage = (p: Person) => p.id !== me.person.id && (me.is_mgt || !p.roles.some((r) => CONTROL.includes(r.role)));
  const addFields: FieldSpec[] = [
    { name: 'full_name', label: 'Full name', required: true },
    { name: 'email', label: 'Email (sign-in name)', required: true },
    { name: 'role_code', label: 'Role', type: 'select', required: true, defaultValue: 'EMP', options: roleChoices },
    { name: 'primary_division_id', label: 'Division', type: 'division' },
    { name: 'scope_type', label: 'The role applies to', type: 'select', required: true, defaultValue: 'company', options: [{ value: 'company', label: 'The company' }, { value: 'division', label: 'Their division only' }] },
    { name: 'job_title', label: 'Job title' },
    { name: 'phone', label: 'Phone' },
    ...mandateField,
  ];

  return (
    <>
      <div>
        <PageHeader
          back={{ href: '/admin', label: 'Administration' }}
          title="People, roles and logins"
          actions={<Action label="Add user" operation="person.add" variant="primary" redirectTo="/admin/people?added={person_id}" description="They are active at once. The next step creates their login." fields={addFields} />}
        >
          <p className="mt-2 max-w-2xl text-sm text-muted">
            Management and the platform operator add users, change their role, details and sign-in email, and suspend an account. Management, operator, signatory and audit roles also need another manager. Everything is recorded, and the person is told. Technical and financial authority are not roles: they are set under “Who decides”.
          </p>
        </PageHeader>
      </div>
      {fresh && mayManage(fresh) ? (
        <Section title={fresh.name + ' was added'} className="mb-5">
          <div className="px-4 py-4">
            <p className="mb-3 max-w-2xl text-sm text-muted">Create their login now. You get a link that works once: give it to them, and they choose their own password. They sign in with <span className="font-semibold">{fresh.email}</span>.</p>
            <LoginLink personId={fresh.id} hasLogin={false} />
          </div>
        </Section>
      ) : null}
      <Section count={people.length} title="Employees">
        {people.length === 0 ? <Empty>No employee records.</Empty> : (
          <ul>
            {people.map((p) => (
              <li key={p.id} className="border-b border-rule px-4 py-3">
                <div className="flex flex-wrap items-start gap-x-3 gap-y-1">
                  <div className="min-w-0 flex-1 basis-60">
                    <p className="font-semibold">{p.name} <span className="num font-normal text-muted">{p.employee_ref}</span></p>
                    <p className="text-sm text-muted">{[p.job_title, p.division, p.email, p.phone].filter(Boolean).join(' · ') || 'No details recorded'}</p>
                    <p className="text-sm text-muted"><span className="num">{p.open_tasks}</span> open task{p.open_tasks === 1 ? '' : 's'}</p>
                  </div>
                  <Badge tone={p.status === 'active' ? 'ok' : p.status === 'departed' ? 'neutral' : 'warn'}>{p.status === 'active' ? 'Active' : p.status === 'departed' ? 'Left' : p.status === 'suspended' ? 'Suspended' : 'Not yet active'}</Badge>
                  <Badge tone={p.has_login ? 'info' : 'neutral'}>{p.has_login ? 'Has login' : 'No login'}</Badge>
                </div>
                <ul className="mt-2 flex flex-wrap gap-2 empty:hidden">
                  {p.roles.length === 0 ? <li className="text-sm text-muted">Employee access only</li> : p.roles.map((r) => (
                    <li key={r.id} className="inline-flex max-w-full flex-wrap items-center gap-x-1.5 rounded-sm bg-sunken px-3 py-1 text-sm">
                      <span className="font-semibold">{ROLE_NAMES[r.role] ?? r.role}</span>
                      <span className="text-muted">{r.scope_type === 'company' ? 'company' : r.division ?? r.project ?? r.process ?? r.scope_type}{r.valid_until ? ` until ${fmtDate(r.valid_until)}` : ''}</span>
                      {(me.is_mgt || mayManage(p)) ? <Action label="Remove" operation="role.revoke" base={{ role_assignment_id: r.id }} size="sm" variant="quiet" title={`Remove ${ROLE_NAMES[r.role] ?? r.role} from ${p.name}`} description="Open decisions routed through this role are re-routed or flagged as exceptions." fields={[{ name: 'reason', label: 'Reason', type: 'textarea', required: true }]} /> : null}
                    </li>
                  ))}
                </ul>
                <div className="mt-2 -ml-3 flex flex-wrap items-start gap-1 empty:hidden">
                  {mayManage(p) && p.status === 'active' ? (
                    <Action
                      label="Change role" operation="person.change_role" base={{ person_id: p.id }} size="sm" variant="secondary"
                      title={`Change the role of ${p.name}`} description="It replaces their present company and division roles at once. Roles in one project or process stay."
                      fields={[
                        { name: 'role_code', label: 'New role', type: 'select', required: true, options: roleChoices, defaultValue: p.roles.find((r) => ['company', 'division'].includes(r.scope_type))?.role ?? 'EMP' },
                        { name: 'scope_type', label: 'The role applies to', type: 'select', required: true, defaultValue: 'company', options: [{ value: 'company', label: 'The company' }, { value: 'division', label: 'Their division only' }] },
                        ...mandateField,
                        { name: 'reason', label: 'Reason', type: 'textarea', required: true },
                      ]}
                    />
                  ) : null}
                  {me.is_mgt || mayManage(p) ? <Action label="Edit" operation="person.save" base={{ person_id: p.id, ...(p.has_login || !me.is_mgt ? { email: p.email } : {}) }} size="sm" variant="quiet" title={`Edit ${p.name}`} fields={personFields(p)} /> : null}
                  {me.is_mgt && p.status === 'active' ? (
                    <Action
                      label="Add another role" operation="role.request_grant" base={{ person_id: p.id }} size="sm" variant="quiet" redirectTo="/approvals/{request_id}"
                      title={`Grant a role to ${p.name}`} description="Another manager decides the grant. You cannot approve a grant you requested."
                      fields={[
                        { name: 'role_code', label: 'Role', type: 'select', required: true, options: roleOptions },
                        { name: 'scope_type', label: 'Applies to', type: 'select', required: true, defaultValue: 'company', options: [{ value: 'company', label: 'The company' }, { value: 'division', label: 'One division' }, { value: 'project', label: 'One project' }, { value: 'process', label: 'One company process' }] },
                        { name: 'division_id', label: 'Division', type: 'division', showIf: { field: 'scope_type', equals: 'division' } },
                        { name: 'project_id', label: 'Project', type: 'select', options: projects, showIf: { field: 'scope_type', equals: 'project' } },
                        { name: 'process_id', label: 'Company process', type: 'select', options: processes, showIf: { field: 'scope_type', equals: 'process' } },
                        { name: 'mandate_ref', label: 'Mandate reference and limits', help: 'Required for a signatory (SIGN).' },
                        { name: 'valid_until', label: 'Ends', type: 'datetime' },
                        { name: 'reason', label: 'Reason', type: 'textarea', required: true },
                      ]}
                    />
                  ) : null}
                  {mayManage(p) && (me.is_mgt || p.status !== 'departed') ? (
                    p.status === 'active' ? (
                      <>
                        <Action label="Suspend" operation="person.set_status" base={{ person_id: p.id, status: 'suspended' }} size="sm" variant="quiet" title={`Suspend ${p.name}`} description="Access stops at once. Their open work is listed as exceptions for reassignment." fields={[{ name: 'reason', label: 'Reason', type: 'textarea', required: true }]} />
                        {me.is_mgt ? <Action label="Mark as left" operation="person.set_status" base={{ person_id: p.id, status: 'departed' }} size="sm" variant="quiet" title={`${p.name} has left`} description="Access stops at once. Their history stays. Their open work is listed as exceptions for reassignment." fields={[{ name: 'reason', label: 'Reason', type: 'textarea', required: true }]} /> : null}
                      </>
                    ) : <Action label="Activate" operation="person.set_status" base={{ person_id: p.id, status: 'active' }} size="sm" confirm={`Activate ${p.name}? They can sign in once they have a login.`} />
                  ) : null}
                  {mayManage(p) && p.has_login ? <ChangeEmail personId={p.id} name={p.name} email={p.email} /> : null}
                  {mayManage(p) && p.status === 'active' ? <LoginLink personId={p.id} hasLogin={p.has_login} /> : null}
                  {mayManage(p) && p.has_login ? <RemoveTwoStep personId={p.id} name={p.name} /> : null}
                </div>
              </li>
            ))}
          </ul>
        )}
      </Section>
    </>
  );
}
