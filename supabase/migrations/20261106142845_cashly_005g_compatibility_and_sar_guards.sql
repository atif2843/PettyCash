alter table public.cash_returns alter column currency_code set default 'SAR';
alter table public.cash_returns add constraint cash_returns_currency_sar_check check(currency_code='SAR');

create or replace function public.get_cash_account_balance(p_cash_account_id uuid)
returns bigint language plpgsql stable security definer set search_path='' as $$
declare org_id uuid; balance bigint;
begin
 select organization_id into org_id from public.cash_accounts where id=p_cash_account_id;
 if not found or not private.is_active_organization_member(org_id) or not private.has_organization_role(org_id,'admin'::public.organization_member_role) then
  raise exception 'Only active organization administrators can view cash account balances';
 end if;
 select coalesce(sum(case when direction='in' then amount_minor else -amount_minor end),0)
 into balance from public.cash_transactions where cash_account_id=p_cash_account_id;
 return balance;
end $$;
revoke all on function public.get_cash_account_balance(uuid) from public,anon;
grant execute on function public.get_cash_account_balance(uuid) to authenticated;

create or replace function public.close_cash_request(p_request_id uuid)
returns boolean language plpgsql security definer set search_path='' as $$
declare allocation_id uuid;
begin
 select id into allocation_id from public.cash_allocations where request_id=p_request_id;
 if allocation_id is null then raise exception 'Cash allocation does not exist for this request'; end if;
 return public.close_cash_allocation(allocation_id);
end $$;
revoke all on function public.close_cash_request(uuid) from public,anon;
grant execute on function public.close_cash_request(uuid) to authenticated;;
