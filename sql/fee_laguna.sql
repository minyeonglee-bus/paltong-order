-- 🛵 라구나도 무조건 ₱500 (사장님 12/30). 카비테 다음 순서의 지역으로 추가. ₱500 이상 지역은 20km 규칙(₱400)보다 먼저
-- "Laguna Street"(톤도 등) 같은 거리 이름에 걸리지 않게 도시 이름·", Philippines" 형태만 키워드로 씀
update public.shop_settings s set delivery_zones = (
  select jsonb_agg(z order by i) from (
    select z, i * 10 i from jsonb_array_elements(s.delivery_zones) with ordinality t(z, i) where z->>'name' not like '라구나%'
    union all
    select jsonb_build_object('name', '라구나 Laguna', 'fee', 500, 'free_over', null, 'keywords', jsonb_build_array(
      '라구나', '비냔', '칼람바', '산타로사', 'laguna, philippines', 'laguna philippines', 'laguna calabarzon', 'laguna, calabarzon', 'laguna 필리핀',
      'binan, laguna', 'binan laguna', 'binan city', 'city of binan', 'santa rosa, laguna', 'santa rosa laguna', 'santa rosa city', 'sta. rosa, laguna', 'sta rosa laguna',
      'san pedro, laguna', 'san pedro laguna', 'san pedro city', 'calamba, laguna', 'calamba laguna', 'calamba city', 'cabuyao', 'los banos, laguna', 'los banos laguna', 'nuvali')), 15
  ) x)
where id = 1;

create or replace function public.delivery_zone(p_addr text, p_lat double precision, p_lng double precision) returns jsonb
language sql stable security definer set search_path to 'public' as $$
  select case when (z.z->>'fee')::int >= 500 then z.z
              when p_lat between 4 and 22 and p_lng between 116 and 127 and public.road_km(s.store_lat, s.store_lng, p_lat, p_lng) >= 20
                then jsonb_build_object('name', '20km 이상 20km+', 'fee', 400, 'free_over', null)
              else z.z end
    from public.shop_settings s, (select public.match_zone(p_addr) z) z where s.id = 1;
$$;

create or replace function public.rider_fee_for(p_fee numeric, p_addr text) returns numeric language sql stable as $$
  select case when coalesce(public.match_zone(p_addr)->>'name', '') ~ '^(카비테|라구나)' then 500
              when coalesce(p_fee, 0) <= 200 then 0
              when p_fee = 250 then 100
              when p_fee = 400 then 200
              when p_fee = 500 then 500
              else null end
$$;
