-- 2027-01-01 owner: 손님 배달비 ₱400 → 라이더 ₱250 (이전 ₱200). 나머지는 그대로. 이후 배달완료 건부터.
create or replace function public.rider_fee_for(p_fee numeric, p_addr text) returns numeric language sql stable as $$
  select case when coalesce(public.match_zone(p_addr)->>'name', '') ~ '^(카비테|라구나)' then 500
              when coalesce(p_fee, 0) <= 200 then 0
              when p_fee = 250 then 100
              when p_fee = 400 then 250
              when p_fee = 500 then 500
              else null end
$$;

-- "규칙 없음" 알림 문구도 같이
do $do$
declare d text := pg_get_functiondef('public.orders_rider_fee_auto()'::regprocedure);
begin
  if position('400→200' in d) = 0 then raise exception 'anchor missing'; end if;
  execute replace(d, '400→200', '400→250');
end $do$;
