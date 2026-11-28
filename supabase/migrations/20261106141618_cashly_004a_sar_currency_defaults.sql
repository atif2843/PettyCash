alter table public.cash_accounts alter column currency_code set default 'SAR';
alter table public.petty_cash_requests alter column currency_code set default 'SAR';
alter table public.cash_disbursements alter column currency_code set default 'SAR';;
