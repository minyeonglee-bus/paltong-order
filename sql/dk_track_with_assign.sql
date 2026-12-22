-- 배달K: 기사 위치 링크를 "기사님이 배정됐어요" 문자에 합쳐서 한 번에 보냄 (사장님 2026-12-22)
--  · 출발할 때는 링크를 아직 안 보낸 경우에만 따로 보냄 (배정 때 링크가 없었던 주문)
--  · 웹 주문은 그대로 (주문 화면에 위치 버튼이 있음)
create or replace function public.orders_rider_notify() returns trigger
language plpgsql security definer set search_path to 'public' as $$
declare u text := nullif(trim(new.tracking_url), ''); l_ko text := ''; l_en text := '';
begin
  if new.rider_id is null or new.rider_id is not distinct from old.rider_id then return new; end if;
  if new.status in ('done', 'cancelled') or coalesce(new.order_type, 'delivery') = 'pickup' then return new; end if;
  if new.source = 'external' and new.channel = 'DK' and u ~* 'paltong-order'
     and not exists (select 1 from public.dk_outbox b where b.order_id = new.id and position(u in b.body) > 0) then
    l_ko := E'\n📍 출발하면 아래 링크에서 기사님 위치를 실시간으로 볼 수 있어요 👇\n' || u;
    l_en := E'\n📍 Once your rider leaves, track them live here 👇\n' || u;
  end if;
  perform public.chat_bot_post2(new.id,
    case when old.rider_id is null then '🛵 기사님이 배정됐어요! 곧 출발합니다.' else '🛵 담당 기사님이 바뀌었어요.' end || l_ko,
    case when old.rider_id is null then '🛵 A rider has been assigned! Leaving soon.' else '🛵 Your rider has changed.' end || l_en);
  return new;
end $$;

do $$
declare src text := pg_get_functiondef('public.orders_status_notify()'::regprocedure); n text;
begin
  if position('배정 문자에 링크' in src) > 0 then return; end if;
  n := replace(src, 'if new.rider_id is not null and u is not null and u ~* ''paltong-order'' then',
    'if new.rider_id is not null and u is not null and u ~* ''paltong-order''
         and not exists (select 1 from public.dk_outbox b where b.order_id = new.id and position(u in b.body) > 0) then   -- 배정 문자에 링크를 이미 보냈으면 생략 (사장님 12/22)');
  if n = src then raise exception 'pattern not found'; end if;
  execute n;
end $$;
