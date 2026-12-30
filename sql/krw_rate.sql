-- 💱 네이버페이 포인트 결제 환율: 네이버 환율(하나은행 고시 매매기준율, PHP→KRW) + 0.5원 (사장님 12/30)
alter table public.shop_settings add column if not exists krw_base numeric;
alter table public.shop_settings add column if not exists krw_add numeric not null default 0.5;
alter table public.shop_settings add column if not exists krw_rate_at timestamptz;

-- 환율을 받아 저장하고 FAQ "한화(원화)" 항목의 '원화 금액' 줄을 새 숫자로 바꿈.
-- 값이 이상하거나(10~50원 밖, 직전보다 10% 넘게 차이) 못 받으면 그대로 두고, 3일 넘게 못 받으면 '직원에게 확인'으로 바꿈
create or replace function public.krw_rate_refresh() returns text
language plpgsql security definer set search_path to 'public', 'extensions' as $f$
declare v numeric; o record; r numeric; k text; e text; msg text := 'ok'; faq jsonb;
begin
  begin
    perform set_config('http.timeout_msec', '10000', true);
    select round(replace(content::jsonb->'exchangeInfo'->>'closePrice', ',', '')::numeric, 2) into v
      from extensions.http_get('https://api.stock.naver.com/marketindex/exchange/FX_PHPKRW') where status = 200 and content::jsonb->'exchangeInfo'->>'reutersCode' = 'FX_PHPKRW';
  exception when others then v := null; msg := 'fetch failed: ' || left(sqlerrm, 100);
  end;
  select krw_base, krw_add, krw_rate_at, chat_faq::jsonb as chat_faq into o from shop_settings where id = 1;
  if v is null or v not between 10 and 50
     or (o.krw_base is not null and o.krw_rate_at > now() - interval '3 days' and abs(v / o.krw_base - 1) > 0.1) then
    msg := 'kept old: ' || coalesce(v::text, msg); v := null;
  else
    update shop_settings set krw_base = v, krw_rate_at = now() where id = 1;
    o.krw_base := v; o.krw_rate_at := now();
  end if;
  if o.krw_base is not null and o.krw_rate_at > now() - interval '3 days' then
    r := round(o.krw_base + o.krw_add, 2);
    k := '※ 원화 금액: 총 금액(페소) × ' || r || '원 (예: ₱1,000 → ' || to_char(round(1000 * r), 'FM999,999') || '원)';
    e := '※ Amount in KRW: total (pesos) × ' || r || ' (e.g. ₱1,000 → ' || to_char(round(1000 * r), 'FM999,999') || ' KRW)';
  else
    k := '※ 원화 금액: 직원에게 확인해 주세요';
    e := '※ Amount in KRW: please ask our staff';
  end if;
  select jsonb_agg(case when x->>'q' ~ '한화|원화' then x || jsonb_build_object(
      'a', regexp_replace(x->>'a', '※ 원화 금액:[^\n]*', k), 'a_en', regexp_replace(x->>'a_en', '※ Amount in KRW:[^\n]*', e)) else x end order by i)
    into faq from jsonb_array_elements(o.chat_faq) with ordinality t(x, i);
  if faq is not null and faq is distinct from o.chat_faq then update shop_settings set chat_faq = faq where id = 1; end if;
  return msg || ' · ' || k;
end $f$;
revoke all on function public.krw_rate_refresh() from public, anon, authenticated;
-- 매시 20분
select cron.schedule('paltong-krw-rate', '20 * * * *', 'select public.krw_rate_refresh()');
