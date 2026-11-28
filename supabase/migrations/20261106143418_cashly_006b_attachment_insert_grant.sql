grant insert on public.attachments to authenticated;
revoke update,delete on public.attachments from anon,authenticated;;
