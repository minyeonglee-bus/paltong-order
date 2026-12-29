-- 🍳 조리 시작 때 예상 시간 자동 안내 (사장님 12/24 "조리 시작 시 무조건")
-- 배달K·웹 배달 주문이 조리중(confirmed)이 되는 순간 손님 채팅에 한 번 보냄 (직원 버튼·입금 확인·배달K 동기화 모두)
-- 앞에서 조리 중인 주문 0개 = 치킨 35분(다른 음식도 있으면 35분 이상), 그 외 20~30분 (사장님 12/29) · 1개 = 40분 · 2개 = 50분 · 3개 이상 = 1시간 이상 (사장님 12/29) · 예상보다 더 걸릴 수 있다고 꼭 알림
--   ※ 시간(분)은 chat-ai 의 busyReply (staffroom.ts) 와 같아야 함 — 바꿀 때 같이 바꾸기
-- 제목 [조리시간안내] · 조리 시간만이고 배달 시간은 별도라고 알림 (사장님 12/29, 40분을 도착 시간으로 오해한 DK-19)
-- 제외: 픽업·매장 테이블·예약 주문, 전화 등 채팅이 없는 주문. 첫 줄이 늘 같아서 chat_bot_post2 가 주문당 한 번만 보냄
-- 앞에서 조리 중인 주문 수 — 자동 안내(아래 트리거)와 chat-ai(cookingAhead)가 같이 씀 (사장님 12/25: 매장 테이블도 포함)
-- 배달K·웹·전화: 조리중이고 조리완료 전 (3시간 안) · 테이블: 음식(주류·음료, 서비스 메뉴 제외)이 들어간 지 10분 안
--   테이블은 조리완료를 누르지 않아서 시간으로 셈. 10분 = 사장님이 정한 테이블 조리시간 (12/25)
create or replace function public.cooking_ahead(p_order uuid default null) returns int
language sql stable security definer set search_path = public as $$
  with own as (
    -- 본인 주문이 조리 중이면 그보다 먼저 들어온 것만, 아니면(문의·접수 단계) 지금 조리 중인 것 모두
    select (select case when status = 'confirmed' and cooked_at is null then created_at end from public.orders where id = p_order) as before_at
  ), drinks as (
    select i->>'id' as id from public.menu_config m, jsonb_array_elements(m.data) c, jsonb_array_elements(c->'items') i
     where c->>'cat' ~ '주류|음료'
  )
  select count(*)::int from public.orders o, own
   where o.status = 'confirmed' and o.id is distinct from p_order
     and (
       (o.order_prefix <> 'T' and o.cooked_at is null and o.created_at > now() - interval '3 hours'
         and (own.before_at is null or o.created_at < own.before_at))
       or
       (o.order_prefix = 'T' and o.created_at > now() - interval '12 hours' and exists (
         select 1 from jsonb_array_elements(to_jsonb(o.items)) l
          cross join lateral (select coalesce(nullif(l->>'added_at', '')::timestamptz, o.created_at) as at) f
          where f.at > now() - interval '10 minutes' and (own.before_at is null or f.at < own.before_at)
            and coalesce(l->>'svc', '') <> 'true' and coalesce(l->>'id', '') not in (select id from drinks where id is not null)))
     )
$$;
revoke execute on function public.cooking_ahead(uuid) from public, anon, authenticated;
grant execute on function public.cooking_ahead(uuid) to service_role;

-- 🍗 치킨(뼈·순살·후라이드·영계통구이)이 든 주문인지 — 조리 35분 기준 (사장님 12/29: 영계통구이 7:55 주문 → 8:30 완료). chat-ai/staffroom.ts hasChicken 과 같은 기준
create or replace function public.has_chicken(p_items jsonb) returns boolean
language sql immutable set search_path = public as $$
  select exists (select 1 from jsonb_array_elements(case when jsonb_typeof(p_items) = 'array' then p_items else '[]'::jsonb end) l
    where l->>'id' in ('chicken_bone', 'chicken_boneless', 'chicken_boneless_fried', 'tonggu')
       or (l->>'name' ~ '치킨|통구이' and l->>'name' !~ '치킨\s*무|소스\s*추가|치킨\s*소스'))
$$;
revoke execute on function public.has_chicken(jsonb) from public, anon, authenticated;
grant execute on function public.has_chicken(jsonb) to service_role;

-- 치킨 말고 다른 음식도 있는지 (음료·술·공기밥·소스·치킨무·서비스 제외) → "35분 이상" (사장님 12/29). chat-ai/staffroom.ts hasOtherFood 와 같은 기준
create or replace function public.has_other_food(p_items jsonb) returns boolean
language sql immutable set search_path = public as $$
  select exists (select 1 from jsonb_array_elements(case when jsonb_typeof(p_items) = 'array' then p_items else '[]'::jsonb end) l
    where not public.has_chicken(jsonb_build_array(l)) and coalesce(l->>'svc', '') <> 'true'
      and coalesce(l->>'name', '') !~* '콜라|사이다|로얄|쿨피스|생수|맥주|산미구엘|소주|참이슬|처음처럼|진로|막걸리|^새로|복분자|공기밥|소스|치킨\s*무|수저|젓가락|coke|cola|sprite|royal|coolpis|beer|san\s*mig|soju|water|sauce|radish|(plain|steamed)\s*rice')
$$;
revoke execute on function public.has_other_food(jsonb) from public, anon, authenticated;
grant execute on function public.has_other_food(jsonb) to service_role;

create or replace function public.orders_cook_eta_notify() returns trigger
language plpgsql security definer set search_path = public as $$
declare n int; v_ko text; v_en text; v_c boolean; v_more boolean; v_dk boolean := new.source = 'external' and new.channel = 'DK';
begin
  if new.status <> 'confirmed' or new.cooked_at is not null or new.scheduled_at is not null then return new; end if;
  if tg_op = 'UPDATE' and coalesce(old.status, '') not in ('new', 'accepted', 'awaiting_payment', 'receipt_submitted') then return new; end if;
  if coalesce(new.order_type, 'delivery') = 'pickup' or new.source = 'dine' or new.order_prefix = 'T' then return new; end if;
  if new.source = 'external' and not coalesce(v_dk, false) then return new; end if;
  begin
    n := public.cooking_ahead(new.id);
    if n = 0 then
      v_c := public.has_chicken(to_jsonb(new.items));
      v_more := v_c and public.has_other_food(to_jsonb(new.items));
      v_ko := '조리에 ' || case when v_c then '35' else '20~30' end || '분 ' || case when v_more then '이상' else '정도' end || ' 걸릴 것 같아요. 예상 시간이라 더 걸릴 수 있어요. 배달 시간은 별도이며, 거리와 교통 상황에 따라 달라요. 기다려 주셔서 감사합니다 🙏';
      v_en := 'Cooking should take ' || case when v_more then '35 minutes or more' when v_c then 'about 35 minutes' else 'about 20–30 minutes' end || '. This is an estimate and it may take longer. Delivery time is separate and depends on distance and traffic. Thank you for waiting 🙏';
    else
      v_ko := format('현재 앞에 주문이 %s개 있어요. 조리에 %s 걸릴 것 같아요. 예상 시간이라 더 걸릴 수 있어요. 배달 시간은 별도이며, 거리와 교통 상황에 따라 달라요. 최대한 빨리 조리해서 보내드릴게요. 기다려 주셔서 감사합니다 🙏', n,
                     case when n >= 3 then '1시간 이상' else (30 + 10 * n) || '분 정도' end);
      v_en := format('There %s ahead of yours right now, so cooking should take %s. This is an estimate and it may take longer. Delivery time is separate and depends on distance and traffic. We''ll cook and send it out as fast as we can. Thank you for waiting 🙏',
                     case when n = 1 then 'is 1 order' else 'are ' || n || ' orders' end, case when n >= 3 then '1 hour or more' else 'about ' || (30 + 10 * n) || ' minutes' end);
    end if;
    -- "조리를 시작" 안내는 배달K·웹에서 따로 나가므로 시간만
    perform public.chat_bot_post2(new.id,
      '[조리시간안내]' || E'\n' || v_ko,
      '[Cooking time]' || E'\n' || v_en);
  exception when others then raise warning 'cook eta notify failed: %', sqlerrm;   -- 안내가 실패해도 조리 시작은 막지 않음
  end;
  return new;
end $$;
revoke execute on function public.orders_cook_eta_notify() from public, anon, authenticated;

drop trigger if exists orders_wait_notify on public.orders;
create trigger orders_wait_notify after insert or update of status on public.orders
  for each row execute function public.orders_cook_eta_notify();
