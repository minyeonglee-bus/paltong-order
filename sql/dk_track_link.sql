-- 배달K 주문 + 우리 기사 출발 시: 출발 안내는 배달K가 하니 생략(12/15), 대신 우리 기사 실시간 위치 링크만 한 번 보냄 (사장님 12/20)
create or replace function public.orders_status_notify()
 returns trigger
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare s public.shop_settings; v_ko text; v_en text; u text;
begin
  if new.status is not distinct from old.status then return new; end if;
  select * into s from public.shop_settings where id = 1;
  if new.status = 'confirmed' and old.status in ('awaiting_payment', 'receipt_submitted') then
    v_ko := '💰 입금이 확인됐어요! 지금 바로 조리를 시작합니다 👩‍🍳';
    v_en := '💰 Payment confirmed! We are starting to cook now 👩‍🍳';
  elsif new.status = 'delivering' then
    if new.order_type = 'pickup' then v_ko := s.msg_pickup_ready; v_en := s.msg_pickup_ready_en;
    elsif public.order_courier_name(new) is not null then
      perform public.order_courier_post(new.id);
      return new;
    elsif new.source = 'external' and new.channel = 'DK' then
      -- 배달K가 출발을 직접 알려주므로 출발 문구는 생략 (사장님 12/15) · 우리 기사 위치 링크만 보냄 (사장님 12/20)
      u := nullif(trim(new.tracking_url), '');
      if new.rider_id is not null and u is not null and u ~* 'paltong-order' then
        perform public.chat_bot_post2(new.id,
          '📍 기사님 위치를 아래 링크에서 실시간으로 볼 수 있어요 👇' || E'\n' || u,
          '📍 Track your rider live here 👇' || E'\n' || u);
      end if;
      return new;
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
end $function$;
