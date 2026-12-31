-- 조리시간안내: "앞에 주문이 밀려 있어요" → "앞에 진행 중인 주문이 있어요" (사장님 12/31 20:21). 시간 기준은 그대로
do $m$
declare s text; n text;
begin
  s := pg_get_functiondef('public.orders_cook_eta_notify()'::regprocedure);
  n := replace(replace(s, '현재 앞에 주문이 밀려 있어요.', '현재 앞에 진행 중인 주문이 있어요.'), 'We have orders ahead of yours right now, so', 'There are orders in progress ahead of yours right now, so');
  if n = s or n like '%밀려 있%' then raise exception 'eta anchor'; end if;
  execute n;
  s := pg_get_functiondef('public.dk_inbox_closing_notice()'::regprocedure);
  n := replace(s, '앞에 주문이 밀려 있어 조리에', '앞에 진행 중인 주문이 있어 조리에');
  if n = s or n like '%밀려 있%' then raise exception 'closing anchor'; end if;
  execute n;
end $m$;
