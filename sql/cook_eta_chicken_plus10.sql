-- 🍗 앞 주문이 있을 때 치킨이 들어간 주문은 조리 시간 +10분: 1개 = 50분, 2개 = 1시간, 3개 이상 = 1시간 이상 (사장님 12/31). 치킨이 없으면 그대로 40분·50분
do $m$
declare s text; n text;
begin
  s := pg_get_functiondef('public.orders_cook_eta_notify()'::regprocedure);
  n := replace(s, $a$      v_ko := format('현재 앞에$a$, $a$      v_c := coalesce(public.has_chicken(to_jsonb(new.items)), false);
      v_ko := format('현재 앞에$a$);
  n := replace(n, $a$case when n >= 3 then '1시간 이상' else (30 + 10 * n) || '분 정도' end$a$,
    $a$case when n >= 3 then '1시간 이상' when v_c and n = 2 then '1시간 정도' else (30 + 10 * n + case when v_c then 10 else 0 end) || '분 정도' end$a$);
  n := replace(n, $a$case when n >= 3 then '1 hour or more' else 'about ' || (30 + 10 * n) || ' minutes' end$a$,
    $a$case when n >= 3 then '1 hour or more' when v_c and n = 2 then 'about 1 hour' else 'about ' || (30 + 10 * n + case when v_c then 10 else 0 end) || ' minutes' end$a$);
  if n not like '%v_c := coalesce(%' or n not like '%''1시간 정도''%' or n not like '%''about 1 hour''%' then raise exception 'eta anchor'; end if;
  execute n;
  s := pg_get_functiondef('public.dk_inbox_closing_notice()'::regprocedure);
  n := replace(s, $a$조리에 %s분 정도 걸려서, %s쯤 완성될 것 같아요.', 30 + 10 * n, to_char(l + make_interval(mins => 30 + 10 * n),$a$,
    $a$조리에 %s 정도 걸려서, %s쯤 완성될 것 같아요.', case when n = 2 and coalesce(public.has_chicken(v_items), false) then '1시간' else (30 + 10 * n + case when public.has_chicken(v_items) then 10 else 0 end) || '분' end,
      to_char(l + make_interval(mins => 30 + 10 * n + case when public.has_chicken(v_items) then 10 else 0 end),$a$);
  if n = s then raise exception 'closing anchor'; end if;
  execute n;
end $m$;
