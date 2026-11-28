-- Track when a notification worker claims a job, not when the event was first created.
alter table public.notification_outbox add column claimed_at timestamptz;

update public.notification_outbox
set claimed_at=now()
where status='processing' and claimed_at is null;

create index notification_outbox_claimed_at_idx
on public.notification_outbox(claimed_at)
where status='processing';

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
  set status='pending',claimed_at=null
  where status='processing'
    and claimed_at < now()-interval '15 minutes'
    and attempts < 5;

  update public.notification_outbox
  set status='failed',
      claimed_at=null,
      last_error=coalesce(last_error,'Delivery worker timed out after 15 minutes.')
  where status='processing'
    and claimed_at < now()-interval '15 minutes'
    and attempts >= 5;

  return query
  with candidates as (
    select id from public.notification_outbox
    where status in ('pending','failed') and attempts<5
    order by created_at
    for update skip locked
    limit greatest(1,least(coalesce(p_limit,50),200))
  )
  update public.notification_outbox n
  set status='processing',attempts=n.attempts+1,last_error=null,claimed_at=now()
  from candidates c
  where n.id=c.id
  returning n.*;
end;
$function$;

create or replace function public.complete_notification_delivery(
 p_notification_id uuid,p_success boolean,p_error text default null
) returns void
language plpgsql
security definer
set search_path=''
as $function$
begin
  if current_setting('request.jwt.claim.role',true)<>'service_role' then
    raise exception 'Service role is required to complete notifications.';
  end if;
  update public.notification_outbox
  set status=case when p_success then 'sent' else 'failed' end,
      sent_at=case when p_success then now() else null end,
      claimed_at=null,
      last_error=case when p_success then null else left(nullif(p_error,''),1000) end
  where id=p_notification_id and status='processing';
end;
$function$;

revoke all on function public.claim_notification_outbox(integer) from public,anon,authenticated;
grant execute on function public.claim_notification_outbox(integer) to service_role;
revoke all on function public.complete_notification_delivery(uuid,boolean,text) from public,anon,authenticated;
grant execute on function public.complete_notification_delivery(uuid,boolean,text) to service_role;;
