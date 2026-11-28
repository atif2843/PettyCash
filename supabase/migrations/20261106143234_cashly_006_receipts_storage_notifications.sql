-- Cashly migration 006: private receipts, attachment metadata policies, and notification outbox hardening.

-- 1) Private receipt bucket: allow common invoice and receipt formats only.
update storage.buckets
set public = false,
    file_size_limit = 10485760,
    allowed_mime_types = array['application/pdf','image/jpeg','image/png','image/webp']
where id = 'receipts';

do $bucket_check$
begin
  if not exists (select 1 from storage.buckets where id='receipts' and public=false) then
    raise exception 'Private receipts bucket is missing; migration cannot continue.';
  end if;
end
$bucket_check$;

-- 2) Attachment metadata constraints and lookup indexes.
alter table public.attachments
  add constraint attachments_size_limit_check
  check (size_bytes is null or size_bytes <= 10485760),
  add constraint attachments_mime_allowlist_check
  check (mime_type is null or mime_type in ('application/pdf','image/jpeg','image/png','image/webp')),
  add constraint attachments_storage_path_owner_prefix_check
  check (
    split_part(storage_path,'/',1)=organization_id::text
    and split_part(storage_path,'/',2)=uploaded_by::text
    and array_length(string_to_array(storage_path,'/'),1)=3
  );

create index if not exists attachments_request_idx
  on public.attachments(organization_id,request_id)
  where request_id is not null;
create index if not exists attachments_expense_line_idx
  on public.attachments(organization_id,expense_line_id)
  where expense_line_id is not null;

-- Requester can read their own request attachments; admins and approvers can review
-- attachments connected to organization workflows.
create policy attachments_requester_read
on public.attachments for select to authenticated
using (
  private.is_active_organization_member(organization_id)
  and request_id is not null
  and exists (
    select 1 from public.petty_cash_requests r
    where r.id=attachments.request_id
      and r.organization_id=attachments.organization_id
      and r.requester_id=(select auth.uid())
  )
);

create policy attachments_approver_read_all
on public.attachments for select to authenticated
using (
  private.is_active_organization_member(organization_id)
  and private.has_organization_role(organization_id,'approver'::public.organization_member_role)
);

-- Only the request owner or expense-report owner can register an attachment.
create policy attachments_insert_by_parent_owner
on public.attachments for insert to authenticated
with check (
  uploaded_by=(select auth.uid())
  and private.is_active_organization_member(organization_id)
  and split_part(storage_path,'/',1)=organization_id::text
  and split_part(storage_path,'/',2)=(select auth.uid())::text
  and array_length(string_to_array(storage_path,'/'),1)=3
  and (size_bytes is null or size_bytes between 1 and 10485760)
  and (mime_type is null or mime_type in ('application/pdf','image/jpeg','image/png','image/webp'))
  and (
    (
      request_id is not null
      and expense_line_id is null
      and exists (
        select 1 from public.petty_cash_requests r
        where r.id=attachments.request_id
          and r.organization_id=attachments.organization_id
          and r.requester_id=(select auth.uid())
      )
    )
    or
    (
      expense_line_id is not null
      and request_id is null
      and exists (
        select 1
        from public.expense_lines l
        join public.expense_reports er
          on er.id=l.expense_report_id and er.organization_id=l.organization_id
        join public.cash_allocations a
          on a.id=er.allocation_id and a.organization_id=er.organization_id
        where l.id=attachments.expense_line_id
          and l.organization_id=attachments.organization_id
          and er.submitted_by=(select auth.uid())
          and a.employee_id=(select auth.uid())
      )
    )
  )
);

-- 3) Replace broad storage policies with organization/user scoped upload and
-- attachment-backed download access. Object paths must be:
-- <organization_uuid>/<uploader_uuid>/<random_uuid>.<extension>
drop policy if exists receipt_uploads_by_active_members on storage.objects;
drop policy if exists receipt_downloads_by_attachment_access on storage.objects;

create policy receipt_uploads_by_active_members
on storage.objects for insert to authenticated
with check (
  bucket_id='receipts'
  and array_length(storage.foldername(name),1)=2
  and (storage.foldername(name))[1] in (
    select om.organization_id::text
    from public.organization_members om
    where om.user_id=(select auth.uid())
      and om.is_active
  )
  and (storage.foldername(name))[2]=(select auth.uid())::text
  and storage.filename(name) ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(pdf|jpg|jpeg|png|webp)$'
);

create policy receipt_downloads_by_attachment_access
on storage.objects for select to authenticated
using (
  bucket_id='receipts'
  and exists (
    select 1
    from public.attachments att
    where att.storage_path=objects.name
      and att.organization_id::text=(storage.foldername(objects.name))[1]
      and private.is_active_organization_member(att.organization_id)
      and (
        att.uploaded_by=(select auth.uid())
        or private.has_organization_role(att.organization_id,'admin'::public.organization_member_role)
        or private.has_organization_role(att.organization_id,'approver'::public.organization_member_role)
        or exists (
          select 1 from public.petty_cash_requests r
          where r.id=att.request_id
            and r.organization_id=att.organization_id
            and r.requester_id=(select auth.uid())
        )
        or exists (
          select 1
          from public.expense_lines l
          join public.expense_reports er
            on er.id=l.expense_report_id and er.organization_id=l.organization_id
          where l.id=att.expense_line_id
            and l.organization_id=att.organization_id
            and er.submitted_by=(select auth.uid())
        )
      )
  )
);

-- 4) Notification queue indexes for recipient inbox and service worker claims.
create index if not exists notification_outbox_recipient_created_idx
  on public.notification_outbox(organization_id,user_id,created_at desc);
create index if not exists notification_outbox_pending_created_idx
  on public.notification_outbox(created_at)
  where status in ('pending','failed');

-- Do not allow clients to enqueue, claim, or complete delivery records directly.
revoke insert,update,delete on public.notification_outbox from anon,authenticated;
grant select on public.notification_outbox to authenticated;

-- Route audit notifications only to relevant workflow participants instead of
-- broadcasting every audit event to every employee in the organization.
create or replace function public.enqueue_audit_notification()
returns trigger
language plpgsql
security definer
set search_path=''
as $function$
begin
  if new.action='expense_report_saved' then
    return new;
  end if;

  insert into public.notification_outbox(
    organization_id,user_id,event_type,payload
  )
  select distinct
    new.organization_id,
    om.user_id,
    new.action,
    jsonb_build_object(
      'entity_type',new.entity_type,
      'entity_id',new.entity_id,
      'actor_id',new.actor_id,
      'metadata',coalesce(new.metadata,'{}'::jsonb)
    )
  from public.organization_members om
  where om.organization_id=new.organization_id
    and om.is_active
    and om.user_id<>new.actor_id
    and (
      (
        new.entity_type='petty_cash_request'
        and exists (
          select 1 from public.petty_cash_requests r
          where r.id=new.entity_id
            and r.organization_id=new.organization_id
            and r.requester_id=om.user_id
        )
      )
      or
      (
        new.entity_type='petty_cash_request'
        and (
          private.has_organization_role(new.organization_id,'admin'::public.organization_member_role)
          or private.has_organization_role(new.organization_id,'approver'::public.organization_member_role)
        )
      )
      or
      (
        new.entity_type='expense_report'
        and exists (
          select 1 from public.expense_reports er
          where er.id=new.entity_id
            and er.organization_id=new.organization_id
            and er.submitted_by=om.user_id
        )
      )
      or
      (
        new.entity_type='expense_report'
        and (
          private.has_organization_role(new.organization_id,'admin'::public.organization_member_role)
          or private.has_organization_role(new.organization_id,'approver'::public.organization_member_role)
        )
      )
      or
      (
        new.entity_type='cash_disbursement'
        and exists (
          select 1 from public.cash_disbursements d
          where d.id=new.entity_id
            and d.organization_id=new.organization_id
            and d.received_by=om.user_id
        )
      )
      or
      (
        new.entity_type='cash_return'
        and exists (
          select 1 from public.cash_returns cr
          where cr.id=new.entity_id
            and cr.organization_id=new.organization_id
            and cr.received_from=om.user_id
        )
      )
      or
      (
        new.entity_type='cash_allocation'
        and exists (
          select 1 from public.cash_allocations a
          where a.id=new.entity_id
            and a.organization_id=new.organization_id
            and a.employee_id=om.user_id
        )
      )
      or
      (
        new.entity_type in ('cash_account','cash_transaction')
        and private.has_organization_role(new.organization_id,'admin'::public.organization_member_role)
      )
      or
      (
        new.entity_type not in ('petty_cash_request','expense_report','cash_disbursement','cash_return','cash_allocation','cash_account','cash_transaction')
        and private.has_organization_role(new.organization_id,'admin'::public.organization_member_role)
      )
    );

  return new;
end;
$function$;

-- Service-role-only claim/complete functions already exist. Recover abandoned
-- processing jobs after 15 minutes, then claim a bounded batch.
create or replace function public.claim_notification_outbox(p_limit integer default 50)
returns setof public.notification_outbox
language plpgsql
security definer
set search_path=''
as $function$
begin
  if current_setting('request.jwt.claim.role',true)<>'service_role' then
    raise exception 'Service role is required to claim notifications.';
  end if;

  update public.notification_outbox
  set status='pending'
  where status='processing'
    and created_at < now()-interval '15 minutes'
    and attempts < 5;

  update public.notification_outbox
  set status='failed',
      last_error=coalesce(last_error,'Delivery worker timed out after 15 minutes.')
  where status='processing'
    and created_at < now()-interval '15 minutes'
    and attempts >= 5;

  return query
  with candidates as (
    select id
    from public.notification_outbox
    where status in ('pending','failed')
      and attempts<5
    order by created_at
    for update skip locked
    limit greatest(1,least(coalesce(p_limit,50),200))
  )
  update public.notification_outbox n
  set status='processing',
      attempts=n.attempts+1,
      last_error=null
  from candidates c
  where n.id=c.id
  returning n.*;
end;
$function$;

revoke all on function public.claim_notification_outbox(integer) from public,anon,authenticated;
grant execute on function public.claim_notification_outbox(integer) to service_role;

revoke all on function public.complete_notification_delivery(uuid,boolean,text) from public,anon,authenticated;
grant execute on function public.complete_notification_delivery(uuid,boolean,text) to service_role;
;
