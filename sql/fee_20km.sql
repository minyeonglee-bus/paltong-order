-- 🛵 주문웹 배달비 20km 규칙 (사장님 12/30): 카비테 ₱500 → 가게에서 도로 기준 20km 이상 ₱400 (무료배달 없음) → 나머지는 지역표
-- 견적(quote_delivery)과 주문 접수(place_order)가 이 함수 하나를 같이 씀. 거리 = road_km (직선 × 1.3). 좌표가 없으면 지역표만
create or replace function public.delivery_zone(p_addr text, p_lat double precision, p_lng double precision) returns jsonb
language sql stable security definer set search_path to 'public' as $$
  select case when z.z->>'name' like '카비테%' then z.z
              when p_lat between 4 and 22 and p_lng between 116 and 127 and public.road_km(s.store_lat, s.store_lng, p_lat, p_lng) >= 20
                then jsonb_build_object('name', '20km 이상 20km+', 'fee', 400, 'free_over', null)
              else z.z end
    from public.shop_settings s, (select public.match_zone(p_addr) z) z where s.id = 1;
$$;
revoke all on function public.delivery_zone(text, double precision, double precision) from public, anon, authenticated;

do $do$
declare d text;
begin
  d := pg_get_functiondef('public.quote_delivery(double precision,double precision,text)'::regprocedure);
  if (length(d) - length(replace(d, 'public.match_zone(p_addr)', ''))) <> length('public.match_zone(p_addr)') then raise exception 'quote_delivery: match <> 1'; end if;
  execute replace(d, 'public.match_zone(p_addr)', 'public.delivery_zone(p_addr, p_lat, p_lng)');
  d := pg_get_functiondef('public.place_order(jsonb)'::regprocedure);
  if (length(d) - length(replace(d, 'public.match_zone(v_addr)', ''))) <> length('public.match_zone(v_addr)') then raise exception 'place_order: match <> 1'; end if;
  execute replace(d, 'public.match_zone(v_addr)', 'public.delivery_zone(v_addr, v_lat, v_lng)');
end $do$;
