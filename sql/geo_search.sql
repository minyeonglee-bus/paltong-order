-- 🗺 주소 → 좌표 (Photon 무료 지도 검색). chat-ai 가 배달비 거리 계산에 씀 (사장님 12/30). 서버(service_role)만 호출 가능
create or replace function public.geo_search(p_q text) returns jsonb
language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare s public.shop_settings; r extensions.http_response;
begin
  if length(trim(coalesce(p_q, ''))) < 3 then return '[]'::jsonb; end if;
  select * into s from public.shop_settings where id = 1;
  perform extensions.http_set_curlopt('CURLOPT_TIMEOUT_MS', '4000');
  r := extensions.http_get('https://photon.komoot.io/api/?limit=3&lang=en&bbox=116.9,4.5,126.7,21.2&lat=' || s.store_lat || '&lon=' || s.store_lng || '&q=' || extensions.urlencode(left(p_q, 200)));
  if r.status <> 200 then return '[]'::jsonb; end if;
  return coalesce(r.content::jsonb -> 'features', '[]'::jsonb);
exception when others then return '[]'::jsonb;   -- 지도 검색이 안 되면 지역표만 사용
end $$;
revoke all on function public.geo_search(text) from public, anon, authenticated;
grant execute on function public.geo_search(text) to service_role;
