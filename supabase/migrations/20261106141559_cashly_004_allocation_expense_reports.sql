-- Cashly migration 004: allocation-based expense reports and SAR default
-- Preserve historical reports and their original disbursement links.

alter table public.organizations
  alter column currency_code set default 'SAR';

alter table public.expense_reports
  add column allocation_id uuid,
  add column review_comments text;

update public.expense_reports er
set allocation_id = a.id
from public.cash_disbursements d
join public.cash_allocations a
  on a.organization_id = d.organization_id
 and a.request_id = d.request_id
where er.organization_id = d.organization_id
  and er.disbursement_id = d.id
  and er.allocation_id is null;

do $migration_check$
begin
  if exists (select 1 from public.expense_reports where allocation_id is null) then
    raise exception 'Migration blocked: one or more existing expense reports could not be mapped to a cash allocation.';
  end if;
end
$migration_check$;

alter table public.expense_reports
  alter column allocation_id set not null,
  alter column disbursement_id drop not null;

alter table public.expense_reports
  drop constraint if exists expense_reports_one_per_disbursement_unique;

alter table public.expense_reports
  add constraint expense_reports_org_allocation_fk
  foreign key (organization_id, allocation_id)
  references public.cash_allocations(organization_id, id)
  on delete restrict;

create unique index expense_reports_one_per_allocation_unique
  on public.expense_reports(allocation_id);

alter table public.expense_reports
  add constraint expense_reports_review_comments_check
  check (review_comments is null or (length(btrim(review_comments)) between 1 and 2000));

create index expense_reports_allocation_status_idx
  on public.expense_reports(allocation_id, status);

create table public.expense_report_reviews (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  expense_report_id uuid not null,
  reviewer_id uuid not null,
  decision public.approval_decision not null,
  comments text,
  created_at timestamptz not null default now(),
  constraint expense_report_reviews_org_id_unique unique (organization_id, id),
  constraint expense_report_reviews_org_report_fk
    foreign key (organization_id, expense_report_id)
    references public.expense_reports(organization_id, id) on delete restrict,
  constraint expense_report_reviews_reviewer_fk
    foreign key (organization_id, reviewer_id)
    references public.organization_members(organization_id, user_id) on delete restrict,
  constraint expense_report_reviews_comments_check
    check (comments is null or (length(btrim(comments)) between 1 and 2000))
);

create index expense_report_reviews_report_created_idx
  on public.expense_report_reviews(expense_report_id, created_at desc);

alter table public.expense_report_reviews enable row level security;

create policy expense_report_reviews_read_participants
on public.expense_report_reviews
for select to authenticated
using (
  private.is_active_organization_member(organization_id)
  and exists (
    select 1
    from public.expense_reports er
    where er.organization_id = expense_report_reviews.organization_id
      and er.id = expense_report_reviews.expense_report_id
      and (
        er.submitted_by = (select auth.uid())
        or er.reviewed_by = (select auth.uid())
        or private.has_organization_role(organization_id, 'admin'::public.organization_member_role)
        or private.has_organization_role(organization_id, 'approver'::public.organization_member_role)
      )
  )
);

revoke insert, update, delete on public.expense_report_reviews from anon, authenticated;
grant select on public.expense_report_reviews to authenticated;

-- The old RPC was keyed to one disbursement. Replace it with allocation-based save.
drop function public.save_expense_report(uuid, jsonb, boolean);

create function public.save_expense_report(
  p_allocation_id uuid,
  p_lines jsonb,
  p_submit boolean default false
) returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := (select auth.uid());
  v_allocation public.cash_allocations%rowtype;
  v_report public.expense_reports%rowtype;
  v_report_id uuid;
  v_total bigint;
  v_disbursed bigint;
  v_line jsonb;
  v_amount_text text;
  v_expense_date date;
begin
  if v_user_id is null then
    raise exception 'Authentication is required.';
  end if;
  if p_allocation_id is null then
    raise exception 'A cash allocation is required.';
  end if;
  if p_lines is null or jsonb_typeof(p_lines) <> 'array' then
    raise exception 'Expense lines must be a JSON array.';
  end if;

  select a.* into v_allocation
  from public.cash_allocations a
  where a.id = p_allocation_id
  for update;

  if not found
     or not private.is_active_organization_member(v_allocation.organization_id)
     or v_allocation.employee_id <> v_user_id then
    raise exception 'Cash allocation does not exist or is not accessible.';
  end if;
  if v_allocation.status <> 'active' then
    raise exception 'Only active cash allocations can receive expense reports.';
  end if;

  select coalesce(sum(d.amount_minor), 0)
    into v_disbursed
  from public.cash_disbursements d
  where d.allocation_id = v_allocation.id;

  if v_disbursed <= 0 then
    raise exception 'Cash must be disbursed before expenses can be submitted.';
  end if;

  select er.* into v_report
  from public.expense_reports er
  where er.allocation_id = v_allocation.id
  for update;

  if found then
    if v_report.submitted_by <> v_user_id
       or v_report.status not in ('draft', 'returned_for_correction') then
      raise exception 'Only your draft or returned expense report can be edited.';
    end if;
    if exists (
      select 1
      from public.expense_lines el
      join public.attachments at on at.organization_id = el.organization_id
                               and at.expense_line_id = el.id
      where el.expense_report_id = v_report.id
    ) then
      raise exception 'Remove existing receipt attachments before replacing expense lines.';
    end if;
    v_report_id := v_report.id;
    delete from public.expense_lines where expense_report_id = v_report_id;
  else
    insert into public.expense_reports (
      organization_id, allocation_id, disbursement_id, submitted_by
    )
    values (
      v_allocation.organization_id, v_allocation.id, null, v_user_id
    )
    returning * into v_report;
    v_report_id := v_report.id;
  end if;

  if jsonb_array_length(p_lines) = 0 and p_submit then
    raise exception 'A submitted expense report must contain at least one line.';
  end if;

  for v_line in select value from jsonb_array_elements(p_lines)
  loop
    if jsonb_typeof(v_line) <> 'object'
       or nullif(btrim(v_line->>'category'), '') is null
       or nullif(btrim(v_line->>'description'), '') is null then
      raise exception 'Each expense line requires category, description, positive amount, and date.';
    end if;

    v_amount_text := v_line->>'amount_minor';
    if v_amount_text is null or v_amount_text !~ '^[0-9]+$'
       or v_amount_text::numeric <= 0
       or v_amount_text::numeric > 9223372036854775807 then
      raise exception 'Each expense line requires a valid positive amount in minor currency units.';
    end if;

    if coalesce(v_line->>'expense_date', '') !~ '^\d{4}-\d{2}-\d{2}$' then
      raise exception 'Each expense line requires a valid expense date.';
    end if;
    v_expense_date := (v_line->>'expense_date')::date;

    insert into public.expense_lines (
      organization_id, expense_report_id, category, description,
      amount_minor, expense_date, merchant
    )
    values (
      v_allocation.organization_id,
      v_report_id,
      btrim(v_line->>'category'),
      btrim(v_line->>'description'),
      (v_amount_text)::bigint,
      v_expense_date,
      nullif(btrim(v_line->>'merchant'), '')
    );
  end loop;

  select coalesce(sum(el.amount_minor), 0)
    into v_total
  from public.expense_lines el
  where el.expense_report_id = v_report_id;

  if v_total > v_disbursed then
    raise exception 'Reported expenses exceed the total cash disbursed for this allocation.';
  end if;

  update public.expense_reports
  set total_minor = v_total,
      status = case when p_submit then 'submitted'::public.expense_report_status
                    else 'draft'::public.expense_report_status end,
      submitted_at = case when p_submit then now() else null end,
      reviewed_by = null,
      reviewed_at = null,
      review_comments = null
  where id = v_report_id;

  insert into public.audit_logs (
    organization_id, actor_id, action, entity_type, entity_id, metadata
  )
  values (
    v_allocation.organization_id,
    v_user_id,
    case when p_submit then 'expense_report_submitted' else 'expense_report_saved' end,
    'expense_report',
    v_report_id,
    jsonb_build_object(
      'allocation_id', v_allocation.id,
      'total_minor', v_total,
      'line_count', jsonb_array_length(p_lines),
      'currency_code', (select o.currency_code from public.organizations o where o.id=v_allocation.organization_id)
    )
  );

  return v_report_id;
exception
  when invalid_text_representation or numeric_value_out_of_range
    or datetime_field_overflow or invalid_datetime_format then
    raise exception 'Expense line contains an invalid amount or date.';
end;
$function$;

revoke all on function public.save_expense_report(uuid, jsonb, boolean) from public, anon;
grant execute on function public.save_expense_report(uuid, jsonb, boolean) to authenticated;

-- Keep the legacy single-disbursement overload inaccessible; it is not allocation-safe.
revoke all on function public.save_expense_report(
  uuid, uuid, text, text, bigint, date, text, public.expense_report_status
) from public, anon, authenticated;

-- Extend the existing review RPC to store latest comments and immutable review history.
create or replace function public.decide_expense_report(
  p_report_id uuid,
  p_decision public.approval_decision,
  p_comments text default null
) returns public.expense_report_status
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := (select auth.uid());
  v_report public.expense_reports%rowtype;
  v_status public.expense_report_status;
  v_disbursed bigint;
  v_clean_comments text := nullif(btrim(coalesce(p_comments, '')), '');
begin
  if v_user_id is null then
    raise exception 'Authentication is required.';
  end if;
  if p_report_id is null or p_decision is null then
    raise exception 'An expense report and decision are required.';
  end if;
  if p_comments is not null and (length(btrim(p_comments))=0 or length(btrim(p_comments))>2000) then
    raise exception 'Comments must contain between 1 and 2000 characters.';
  end if;

  select er.* into v_report
  from public.expense_reports er
  where er.id=p_report_id
  for update;
  if not found then raise exception 'Expense report does not exist.'; end if;
  if v_report.status <> 'submitted' then
    raise exception 'Only submitted expense reports can be reviewed.';
  end if;
  if v_report.submitted_by=v_user_id then
    raise exception 'Users cannot approve their own expense reports.';
  end if;
  if not private.is_active_organization_member(v_report.organization_id)
     or not (
       private.has_organization_role(v_report.organization_id,'admin'::public.organization_member_role)
       or private.has_organization_role(v_report.organization_id,'approver'::public.organization_member_role)
     ) then
    raise exception 'Only organization administrators or approvers can review expense reports.';
  end if;

  case p_decision
    when 'approved' then v_status := 'approved';
    when 'rejected' then v_status := 'rejected';
    when 'returned_for_correction' then v_status := 'returned_for_correction';
    else raise exception 'Unsupported expense report decision.';
  end case;

  if p_decision='approved' then
    select coalesce(sum(d.amount_minor),0) into v_disbursed
    from public.cash_disbursements d
    where d.allocation_id=v_report.allocation_id;
    if v_report.total_minor > v_disbursed then
      raise exception 'Expense total exceeds the total cash disbursed for this allocation.';
    end if;
  end if;

  update public.expense_reports
  set status=v_status,
      reviewed_by=v_user_id,
      reviewed_at=now(),
      review_comments=v_clean_comments
  where id=v_report.id;

  insert into public.expense_report_reviews (
    organization_id,expense_report_id,reviewer_id,decision,comments
  ) values (
    v_report.organization_id,v_report.id,v_user_id,p_decision,v_clean_comments
  );

  insert into public.audit_logs (
    organization_id,actor_id,action,entity_type,entity_id,metadata
  ) values (
    v_report.organization_id,
    v_user_id,
    case p_decision
      when 'approved' then 'expense_report_approved'
      when 'rejected' then 'expense_report_rejected'
      else 'expense_report_returned_for_correction'
    end,
    'expense_report',
    v_report.id,
    jsonb_build_object('decision',p_decision,'comments',v_clean_comments,'status',v_status)
  );

  return v_status;
end;
$function$;

revoke all on function public.decide_expense_report(uuid, public.approval_decision, text) from public, anon;
grant execute on function public.decide_expense_report(uuid, public.approval_decision, text) to authenticated;

-- These older routines assume one disbursement/report per request. Disable until
-- migration 005 installs allocation-aware reconciliation, return and closure routines.
revoke all on function public.record_cash_return(uuid, bigint, text) from public, anon, authenticated;
revoke all on function public.get_cash_request_reconciliation(uuid) from public, anon, authenticated;
revoke all on function public.close_cash_request(uuid) from public, anon, authenticated;
;
