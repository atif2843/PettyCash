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
  set status=case when p_success then 'sent'::public.notification_status else 'failed'::public.notification_status end,
      sent_at=case when p_success then now() else null end,
      claimed_at=null,
      last_error=case when p_success then null else left(nullif(p_error,''),1000) end
  where id=p_notification_id and status='processing';
end;
$function$;
revoke all on function public.complete_notification_delivery(uuid,boolean,text) from public,anon,authenticated;
grant execute on function public.complete_notification_delivery(uuid,boolean,text) to service_role;;
