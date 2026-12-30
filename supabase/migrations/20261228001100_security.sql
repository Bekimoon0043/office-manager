-- 0011 Security: row level security, privileges and storage
--
-- This migration runs LAST so that its revokes cover every table and function created before it.
--
-- Model
--   * A signed-in employee can only SELECT, and only the rows the policies below allow.
--   * No role reachable from the API can insert, update or delete a business table directly.
--     Every change goes through public.command(), which checks the authority for that action.
--   * anon has no access at all.
--   * service_role (worker and bootstrap script, never the browser) may read, call the worker
--     functions and link a login to a person. It does not use public.command().

-- ---------------------------------------------------------------------------------------------
-- Policy helpers
-- ---------------------------------------------------------------------------------------------
create or replace function app.is_active_person()
returns boolean language sql stable security definer set search_path = '' as $$
  select app.current_person_id() is not null
$$;

create or replace function app.i_am(p_role text)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_has_role(app.current_person_id(), p_role)
$$;

create or replace function app.i_oversee()
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_has_role(app.current_person_id(), 'MGT') or app.person_has_role(app.current_person_id(), 'AUD')
$$;

create or replace function app.can_read_issue(p_issue uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.document_issues i where i.id = p_issue and app.can_read_document(i.document_id))
$$;

create or replace function app.can_read_agreement(p_agreement uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.project_agreements a where a.id = p_agreement and app.can_read_project(a.project_id))
$$;

create or replace function app.can_read_custody(p_item uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.custody_items c
     where c.id = p_item
       and (c.custodian_id = app.current_person_id() or c.holder_id = app.current_person_id()
            or app.i_am('DOC') or app.i_oversee()
            or (c.document_id is not null and app.can_read_document(c.document_id))))
$$;

-- storage: a person may upload only into the object path reserved for them by document.begin_upload
create or replace function app.can_upload_object(p_name text)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.document_files f
     where f.storage_path = p_name and f.uploaded_by = app.current_person_id()
       and f.state = 'pending' and f.revision_id is null)
$$;

create or replace function app.can_read_object(p_name text)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.document_files f where f.storage_path = p_name and app.can_read_file(f.id))
$$;

-- ---------------------------------------------------------------------------------------------
-- Row level security on every table. No policy means no access.
-- ---------------------------------------------------------------------------------------------
do $$
declare t record;
begin
  for t in select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
            where n.nspname = 'public' and c.relkind = 'r' loop
    execute format('alter table public.%I enable row level security', t.relname);
  end loop;
end $$;

-- Reference data: every active employee.
do $$
declare t text;
begin
  foreach t in array array['companies', 'divisions', 'roles', 'processes', 'calendars', 'actions', 'filing_classes',
    'registers', 'form_definitions', 'stage_evidence_rules', 'policy_settings', 'parties', 'report_runs',
    'people', 'role_assignments', 'authority_assignments', 'authority_covers'] loop
    execute format('drop policy if exists %I on public.%I', t || '_read', t);
    execute format('create policy %I on public.%I for select to authenticated using ((select app.is_active_person()))',
      t || '_read', t);
  end loop;
end $$;

-- Oversight records.
create policy policy_setting_history_read on public.policy_setting_history for select to authenticated
  using ((select app.i_oversee()) or (select app.i_am('IT')));
create policy routing_changes_read on public.routing_changes for select to authenticated
  using ((select app.i_oversee()));
create policy job_runs_read on public.job_runs for select to authenticated
  using ((select app.i_am('MGT')) or (select app.i_am('IT')));
create policy events_read on public.events for select to authenticated
  using ((select app.i_oversee()) or actor_id = (select app.current_person_id()));
create policy refusal_log_read on public.refusal_log for select to authenticated
  using ((select app.i_oversee()) or actor_id = (select app.current_person_id()));
create policy exceptions_read on public.exceptions for select to authenticated
  using ((select app.i_oversee()) or owner_id = (select app.current_person_id()));

-- Personal records.
create policy inbox_items_read on public.inbox_items for select to authenticated
  using (recipient_id = (select app.current_person_id()));
create policy push_subscriptions_read on public.push_subscriptions for select to authenticated
  using (person_id = (select app.current_person_id()));
create policy access_grants_read on public.access_grants for select to authenticated
  using (person_id = (select app.current_person_id()) or granted_by = (select app.current_person_id()) or (select app.i_oversee()));

-- Approvals.
create policy approval_requests_read on public.approval_requests for select to authenticated
  using (app.can_read_request(id));
create policy approval_gates_read on public.approval_gates for select to authenticated
  using (app.can_read_request(request_id));

-- Documents.
create policy documents_read on public.documents for select to authenticated using (app.can_read_document(id));
create policy document_revisions_read on public.document_revisions for select to authenticated using (app.can_read_revision(id));
create policy document_files_read on public.document_files for select to authenticated using (app.can_read_file(id));
create policy document_links_read on public.document_links for select to authenticated using (app.can_read_document(document_id));
create policy document_issues_read on public.document_issues for select to authenticated using (app.can_read_document(document_id));
create policy document_issue_recipients_read on public.document_issue_recipients for select to authenticated
  using (person_id = (select app.current_person_id()) or app.can_read_issue(issue_id));
create policy document_holds_read on public.document_holds for select to authenticated using (app.can_read_document(document_id));
create policy custody_items_read on public.custody_items for select to authenticated using (app.can_read_custody(id));
create policy custody_movements_read on public.custody_movements for select to authenticated using (app.can_read_custody(item_id));

-- Projects. Commercial figures sit in their own table with the stricter rule.
create policy projects_read on public.projects for select to authenticated using (app.can_read_project(id));
create policy project_commercials_read on public.project_commercials for select to authenticated using (app.can_read_commercial(project_id));
create policy project_agreements_read on public.project_agreements for select to authenticated using (app.can_read_project(project_id));
create policy agreement_checks_read on public.agreement_checks for select to authenticated using (app.can_read_agreement(agreement_id));
create policy work_packages_read on public.work_packages for select to authenticated using (app.can_read_project(project_id));
create policy project_baselines_read on public.project_baselines for select to authenticated using (app.can_read_project(project_id));

-- Work.
create policy tasks_read on public.tasks for select to authenticated using (app.can_read_task(id));
create policy task_submissions_read on public.task_submissions for select to authenticated using (app.can_read_task(task_id));
create policy task_blockers_read on public.task_blockers for select to authenticated using (app.can_read_task(task_id));
create policy task_dependencies_read on public.task_dependencies for select to authenticated using (app.can_read_task(task_id));
create policy task_deadline_requests_read on public.task_deadline_requests for select to authenticated using (app.can_read_task(task_id));

-- Daily logs and reports.
create policy daily_logs_read on public.daily_logs for select to authenticated using (app.can_read_log(id));
create policy reports_read on public.reports for select to authenticated using (app.can_read_report(id));
create policy report_editions_read on public.report_editions for select to authenticated using (app.can_read_report(report_id));

-- Catalogue records.
create policy form_records_read on public.form_records for select to authenticated using (app.can_read_form_record(id));

-- No policy on purpose (internal only): command_log, reference_sequences, timers, notification_deliveries.

-- ---------------------------------------------------------------------------------------------
-- Privileges
-- ---------------------------------------------------------------------------------------------
revoke all on all tables in schema public from public, anon, authenticated, service_role;
revoke all on all sequences in schema public from public, anon, authenticated, service_role;
revoke all on all functions in schema public from public, anon, authenticated, service_role;
revoke all on all functions in schema app from public, anon, authenticated, service_role;
alter default privileges in schema public revoke all on tables from public, anon, authenticated;
alter default privileges in schema public revoke all on sequences from public, anon, authenticated;
alter default privileges in schema public revoke execute on functions from public, anon, authenticated;
alter default privileges in schema app revoke execute on functions from public, anon, authenticated;

grant usage on schema public to authenticated, service_role;
grant usage on schema app to authenticated, service_role;

-- read-only for employees, filtered by the policies above
grant select on all tables in schema public to authenticated;
revoke select on public.command_log, public.reference_sequences, public.timers, public.notification_deliveries
  from authenticated;

-- staff directory: names and posts only. Contact details go through public.admin_people().
revoke select on public.people from authenticated;
grant select (id, company_id, employee_ref, full_name, job_title, primary_division_id, status, is_service_account)
  on public.people to authenticated;

-- an approval's payload can hold commercial figures: it is served by public.get_approval() only
revoke select on public.approval_requests from authenticated;
grant select (id, company_id, ref, action_code, subject_type, subject_id, subject_ref, subject_revision, attempt, chain_id,
              project_id, title, state, requested_by, requested_at, closed_at, close_reason)
  on public.approval_requests to authenticated;

-- push endpoints are write-only for the browser
revoke select on public.push_subscriptions from authenticated;
grant select (id, person_id, user_agent, created_at, last_seen_at, revoked_at) on public.push_subscriptions to authenticated;

-- the one write entry point and the read API
grant execute on function public.command(uuid, text, jsonb) to authenticated;
grant execute on function public.open_file(uuid) to authenticated;
grant execute on function public.whoami() to authenticated;
grant execute on function public.my_work() to authenticated;
grant execute on function public.dashboard() to authenticated;
grant execute on function public.get_approval(uuid) to authenticated;
grant execute on function public.get_task(uuid) to authenticated;
grant execute on function public.get_project(uuid) to authenticated;
grant execute on function public.get_document(uuid) to authenticated;
grant execute on function public.get_form_record(uuid) to authenticated;
grant execute on function public.get_report(uuid, int) to authenticated;
grant execute on function public.routing_overview() to authenticated;
grant execute on function public.routing_preview(jsonb) to authenticated;
grant execute on function public.search(text) to authenticated;
grant execute on function public.audit_trail(int, bigint, text) to authenticated;
grant execute on function public.admin_people() to authenticated;

-- functions the policies call (evaluated as the calling role)
grant execute on function app.current_person_id() to authenticated;
grant execute on function app.is_active_person() to authenticated;
grant execute on function app.i_am(text) to authenticated;
grant execute on function app.i_oversee() to authenticated;
grant execute on function app.can_read_request(uuid) to authenticated;
grant execute on function app.can_read_document(uuid) to authenticated;
grant execute on function app.can_read_revision(uuid) to authenticated;
grant execute on function app.can_read_file(uuid) to authenticated;
grant execute on function app.can_read_issue(uuid) to authenticated;
grant execute on function app.can_read_custody(uuid) to authenticated;
grant execute on function app.can_read_project(uuid) to authenticated;
grant execute on function app.can_read_commercial(uuid) to authenticated;
grant execute on function app.can_read_agreement(uuid) to authenticated;
grant execute on function app.can_read_task(uuid) to authenticated;
grant execute on function app.can_read_log(uuid) to authenticated;
grant execute on function app.can_read_report(uuid) to authenticated;
grant execute on function app.can_read_form_record(uuid) to authenticated;
grant execute on function app.can_upload_object(text) to authenticated;
grant execute on function app.can_read_object(text) to authenticated;

-- worker and bootstrap (service key, server side only)
grant select on all tables in schema public to service_role;
grant execute on function public.worker_tick() to service_role;
grant execute on function public.worker_claim_push(int) to service_role;
grant execute on function public.worker_push_result(uuid, text, text, text[]) to service_role;
grant execute on function public.admin_link_person(uuid, uuid, uuid) to service_role;

-- ---------------------------------------------------------------------------------------------
-- Storage: one private bucket. Files are opened through public.open_file() and a short-lived
-- signed URL. Nobody can replace or delete a stored object through the API.
-- ---------------------------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit)
values ('documents', 'documents', false, 52428800)
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit;

drop policy if exists luxurycon_documents_upload on storage.objects;
create policy luxurycon_documents_upload on storage.objects for insert to authenticated
  with check (bucket_id = 'documents' and app.can_upload_object(name));

drop policy if exists luxurycon_documents_read on storage.objects;
create policy luxurycon_documents_read on storage.objects for select to authenticated
  using (bucket_id = 'documents' and app.can_read_object(name));

-- ---------------------------------------------------------------------------------------------
-- Realtime: the inbox pushes to the signed-in recipient (own rows only, by the policy above).
-- ---------------------------------------------------------------------------------------------
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables
                      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'inbox_items') then
    alter publication supabase_realtime add table public.inbox_items;
  end if;
end $$;
