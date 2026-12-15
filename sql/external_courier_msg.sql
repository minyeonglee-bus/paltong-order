-- 🚚 외부 배송업체(라라무브·그랩)로 보내면 손님에게 그 안내 (사장님 12/13)
-- 외부 배송 = 우리 기사(rider_id) 없음 + (위치 링크가 우리 사이트가 아님 또는 라라무브 기사 이름 있음)
-- · 배달 출발(delivering) 때 외부 배송이면 "배달이 출발했어요" 대신 이 안내
-- · 출발 뒤에 외부 링크가 들어오면 그때 한 번 보냄 (같은 안내는 chat_bot_post2 가 주문당 한 번만)
create or replace function public.order_courier_name(o public.orders) returns text
language sql immutable as $$
  select case
    when o.rider_id is not null then null
    when coalesce(o.tracking_url, '') ~* 'lalamove' or nullif(trim(o.ll_driver_name), '') is not null then '라라무브'
    when coalesce(o.tracking_url, '') ~* 'grab' then '그랩'
    when coalesce(o.tracking_url, '') <> '' and o.tracking_url !~* 'paltong-order' then '라라무브·그랩'
    else null end
$$;

create or replace function public.order_courier_post(p_order uuid) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; n text; ne text; u text;
begin
  select * into o from public.orders where id = p_order;
  n := public.order_courier_name(o);
  if n is null then return; end if;
  ne := replace(replace(replace(n, '라라무브·그랩', 'Lalamove/Grab'), '라라무브', 'Lalamove'), '그랩', 'Grab');
  u := nullif(trim(o.tracking_url), '');
  if u is not null and u !~* 'paltong-order' then   -- 🔗 링크 있으면 바로 같이 보냄 (사장님 12/13)
    perform public.chat_bot_post2(p_order,
      '🚚 외부 배송업체(' || n || ')로 보내드렸어요! 아래 링크에서 배달 위치를 볼 수 있어요 👇' || E'\n' || u,
      '🚚 We sent your order with a delivery partner (' || ne || ')! Track your delivery here 👇' || E'\n' || u);
  else
    perform public.chat_bot_post2(p_order,
      '🚚 외부 배송업체(' || n || ')로 보내드렸어요! 바로 링크 공유해 드릴게요 🙏',
      '🚚 We sent your order with a delivery partner (' || ne || ')! We''ll share the tracking link right away 🙏');
  end if;
end $$;

create or replace function public.orders_status_notify() returns trigger
language plpgsql security definer set search_path = public as $$
declare s public.shop_settings; v_ko text; v_en text;
begin
  if new.status is not distinct from old.status then return new; end if;
  select * into s from public.shop_settings where id = 1;
  if new.status = 'confirmed' and old.status in ('awaiting_payment', 'receipt_submitted') then
    v_ko := '💰 입금이 확인됐어요! 지금 바로 조리를 시작합니다 👩‍🍳';
    v_en := '💰 Payment confirmed! We are starting to cook now 👩‍🍳';
  elsif new.status = 'delivering' then
    if new.order_type = 'pickup' then v_ko := s.msg_pickup_ready; v_en := s.msg_pickup_ready_en;
    elsif public.order_courier_name(new) is not null then
      perform public.order_courier_post(new.id);   -- 🚚 외부 배송업체
      return new;
    elsif new.source = 'external' and new.channel = 'DK' then
      return new;   -- 배달K가 출발을 직접 알려주므로 생략 (사장님 12/15)
    else
      v_ko := s.msg_delivering; v_en := s.msg_delivering_en;
      if new.tracking_url is not null and coalesce(trim(v_ko), '') <> '' then
        v_ko := v_ko || E'\n📍 주문 화면의 ''배달 위치 확인'' 버튼으로 위치를 볼 수 있어요.';
        v_en := coalesce(v_en, '') || E'\n📍 Tap ''Track my rider'' on your order page to see where it is.';
      end if;
    end if;
  elsif new.status = 'done' and coalesce(new.order_type, 'delivery') <> 'pickup' then
    v_ko := s.msg_arrived; v_en := s.msg_arrived_en;
  end if;
  if coalesce(trim(v_ko), '') <> '' then perform public.chat_bot_post2(new.id, v_ko, v_en); end if;
  return new;
end $$;

create or replace function public.orders_track_notify() returns trigger
language plpgsql security definer set search_path = public as $$
declare s public.shop_settings; k text;
begin
  if new.tracking_url is null or new.tracking_url is not distinct from old.tracking_url then return new; end if;
  -- 🚚 출발한 뒤 외부 배송 링크가 들어오면 외부 배송 안내
  if new.status = 'delivering' and coalesce(new.order_type, 'delivery') <> 'pickup' and public.order_courier_name(new) is not null then
    perform public.order_courier_post(new.id);
  end if;
  select * into s from public.shop_settings where id = 1;
  k := lower(trim(coalesce(s.track_keyword, '')));
  if k = '' or coalesce(trim(s.track_msg), '') = '' then return new; end if;
  if position(k in lower(new.tracking_url)) > 0 and position(k in lower(coalesce(old.tracking_url, ''))) = 0 then
    perform public.chat_bot_post2(new.id, s.track_msg, s.track_msg_en);
  end if;
  return new;
end $$;
