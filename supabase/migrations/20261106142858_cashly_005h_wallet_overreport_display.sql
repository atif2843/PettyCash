do $$
declare f text;
begin
 select pg_get_functiondef('public.get_employee_cash_wallet(uuid,uuid)'::regprocedure) into f;
 f:=replace(f,'coalesce(d.amount,0)-coalesce(er.total_minor,0)-coalesce(cr.amount,0)','greatest(coalesce(d.amount,0)-coalesce(er.total_minor,0)-coalesce(cr.amount,0),0)');
 f:=replace(f,'''currently_held_minor'',greatest(coalesce(d.amount,0)-coalesce(er.total_minor,0)-coalesce(cr.amount,0),0)','''currently_held_minor'',greatest(coalesce(d.amount,0)-coalesce(er.total_minor,0)-coalesce(cr.amount,0),0),''overreported_minor'',greatest(coalesce(er.total_minor,0)-coalesce(d.amount,0)-coalesce(cr.amount,0),0)');
 execute f;

 select pg_get_functiondef('public.get_cash_allocation_details(uuid)'::regprocedure) into f;
 f:=replace(f,'''currently_held_minor'',d-coalesce(e.total_minor,0)-c','''currently_held_minor'',greatest(d-coalesce(e.total_minor,0)-c,0),''overreported_minor'',greatest(coalesce(e.total_minor,0)-d-c,0)');
 execute f;

 select pg_get_functiondef('public.get_cash_request_reconciliation(uuid)'::regprocedure) into f;
 f:=replace(f,'held:=d-reported-c;','held:=greatest(d-reported-c,0);');
 f:=replace(f,'''currently_held_minor'',held,','''currently_held_minor'',held,''overreported_minor'',greatest(reported-d-c,0),');
 execute f;
end $$;;
