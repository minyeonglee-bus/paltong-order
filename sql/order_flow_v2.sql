-- 주문 흐름 v2 (사장님 12/2)
--   주문 → 입금확인(현금 제외) → 조리중 → 조리완료 → 기사배정 → 배송출발 → 배송도착 → 완료
--   + 손님에게 가는 메시지 끝에 담당 정보: 기사 배정 전 = 🙋 담당 직원 이름 · ☎ 가게 번호 / 기사 배정 후 = 🛵 기사 이름 · ☎ 기사 번호
--
-- 바뀌는 것
--   1) orders.cooked_at            : '🍳 조리 완료' 누른 시각 (상태는 confirmed 그대로 → 배달K·기사앱·장부 연동 영향 없음)
--   2) admin_cook_done(p_order)    : 조리 완료 + 손님 안내
--   3) admin_start_cooking         : 온라인 결제는 "입금 요청"만 (조리는 입금 확인 후). 현금은 예전처럼 바로 조리중
--   4) admin_accept                : 접수 안내 문구 (입금 확인 후 조리)
--   5) orders_status_notify        : 입금 확인(→confirmed) 때 "입금 확인 · 조리 시작" 안내 추가
--   6) orders_rider_notify  (새)   : 기사 배정 때 손님 안내
--   7) orders_arrive_notify (새)   : 기사가 '배송 도착' 누르면 손님 안내
--   8) chat_bot_post2 / admin_chat_send2 : 메시지 끝에 담당 정보 한 줄
--   9) shop_settings.store_phone   : 가게 대표 번호 (관리자 ⚙ 설정에서 수정)
--  10) rider_orders               : cooked_at 같이 내려줌 (기사 앱 '조리 완료 · 픽업 대기' 표시)
--  11) orders.ll_driver_name / ll_driver_phone : 라라무브 기사 (출발 전에 링크와 같이 입력, 12/2)
--      → 메시지 끝: 🙋 담당 직원 · ☎ 가게 번호 + (기사 정해지면) 🛵 기사 이름 · ☎ 번호 — 둘 다 표시

alter table public.orders add column if not exists cooked_at timestamptz;
alter table public.shop_settings add column if not exists store_phone text;
alter table public.orders add column if not exists ll_driver_name text;
alter table public.orders add column if not exists ll_driver_phone text;
update public.shop_settings set store_phone = '0947 547 5177' where id = 1 and store_phone is null;

-- 담당 정보 (ko, en): 🙋 담당 직원 · ☎ 가게 번호 + 기사 정해지면 🛵 기사 이름 · ☎ 번호 (우리 기사 / 라라무브 기사)
create or replace function public.order_contact_line(p_order uuid)
returns text[] language plpgsql stable security definer set search_path = public as $$
declare o public.orders; r public.riders; ph text; ko text := ''; en text := ''; rn text; rp text; ll boolean := false;
begin
  select * into o from public.orders where id = p_order;
  if not found or o.source in ('external', 'dine') then return array['', '']; end if;
  select nullif(trim(store_phone), '') into ph from public.shop_settings where id = 1;
  if o.staff_name is not null or ph is not null then
    ko := E'\n— ' || coalesce('🙋 담당 ' || o.staff_name, '빨통') || coalesce(' · ☎ ' || ph, '');
    en := E'\n— ' || coalesce('🙋 Staff ' || o.staff_name, 'PAL TONG') || coalesce(' · ☎ ' || ph, '');
  end if;
  if coalesce(o.order_type, 'delivery') <> 'pickup' then
    if o.rider_id is not null then
      select * into r from public.riders where user_id = o.rider_id;
      if found then rn := r.name; rp := nullif(trim(r.phone), ''); end if;
    elsif nullif(trim(o.ll_driver_name), '') is not null then
      rn := trim(o.ll_driver_name); rp := nullif(trim(o.ll_driver_phone), ''); ll := true;
    end if;
    if rn is not null then
      ko := ko || E'\n— 🛵 ' || case when ll then '라라무브 기사 ' else '기사 ' end || rn || coalesce(' · ☎ ' || rp, '');
      en := en || E'\n— 🛵 ' || case when ll then 'Lalamove rider ' else 'Rider ' end || rn || coalesce(' · ☎ ' || rp, '');
    end if;
  end if;
  return array[ko, en];
end $$;
revoke all on function public.order_contact_line(uuid) from public, anon, authenticated;

create or replace function public.chat_bot_post2(p_order uuid, p_ko text, p_en text)
returns void language plpgsql security definer set search_path = public as $$
declare c text[];
begin
  if exists (select 1 from public.orders where id = p_order and source = 'external') then return; end if;
  c := public.order_contact_line(p_order);
  perform public.chat_post_bi(public.chat_order_thread(p_order), 'bot', p_ko || c[1],
    case when coalesce(trim(p_en), '') = '' then p_en else p_en || c[2] end, true);
end $$;

-- 직원이 채팅으로 직접 보내는 메시지 (주문 채팅만)
create or replace function public.admin_chat_send2(p_thread uuid, p_body text, p_en text, p_ko text)
returns void language plpgsql security definer set search_path = public as $$
declare v_order uuid; c text[] := array['', ''];
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  p_body := trim(coalesce(p_body, ''));
  if length(p_body) not between 1 and 1000 then raise exception 'invalid message'; end if;
  select order_id into v_order from public.chat_threads where id = p_thread;
  if v_order is not null then c := public.order_contact_line(v_order); end if;
  insert into public.chat_messages(thread_id, sender, body, body_en, body_ko)
    values (p_thread, 'admin', p_body || c[1],
            nullif(trim(coalesce(p_en, '')), '') || c[2],
            nullif(trim(coalesce(p_ko, '')), '') || c[1]);
  update public.chat_threads set last_at = now(), last_preview = left(p_body, 80), cust_unread = cust_unread + 1, admin_unread = 0
   where id = p_thread;
end $$;

create or replace function public.admin_accept(p_order uuid)
returns void language plpgsql security definer set search_path = public as $$
declare o public.orders; v_ko text; v_en text;
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  update public.orders set status = 'accepted', updated_at = now() where id = p_order and status = 'new' returning * into o;
  if not found then raise exception 'not allowed'; end if;
  if o.payment = 'cash' then
    v_ko := '✅ 주문이 접수되었습니다! 수정되는 부분이 있으면 다시 안내드리겠습니다. 조리가 시작되면 다시 알려드릴게요.';
    v_en := '✅ Your order is accepted! We will let you know if anything changes, and when cooking starts.';
  else
    v_ko := '✅ 주문이 접수되었습니다! 수정되는 부분이 있으면 다시 안내드리겠습니다. 곧 입금 안내를 드리고, 입금이 확인되면 바로 조리를 시작합니다.';
    v_en := '✅ Your order is accepted! We will let you know if anything changes. Payment details are coming — we start cooking as soon as your payment is confirmed.';
  end if;
  if o.scheduled_at is not null then
    v_ko := v_ko || E'\n⏰ 예약 시간 ' || to_char(o.scheduled_at at time zone 'Asia/Manila', 'MM/DD HH24:MI');
    v_en := v_en || E'\n⏰ Scheduled for ' || to_char(o.scheduled_at at time zone 'Asia/Manila', 'Mon DD, HH12:MI AM');
  end if;
  perform public.chat_bot_post2(p_order, v_ko, v_en);
end $$;

create or replace function public.admin_start_cooking(p_order uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found or o.status not in ('new','accepted') then raise exception 'not allowed'; end if;
  if o.delivery_fee is null then raise exception 'fee_required'; end if;
  if o.payment = 'cash' then
    update public.orders set status = 'confirmed', confirmed_at = now(), updated_at = now() where id = p_order returning * into o;
    perform public.chat_bot_post2(p_order,
      '👩‍🍳 조리를 시작했습니다! 최종 금액 ₱' || o.total || ' — '
        || case when o.order_type = 'pickup' then '찾으러 오실 때 현금으로 결제해주세요.' else '현금으로 준비해주세요.' end,
      '👩‍🍳 We started cooking! Total ₱' || o.total || ' — '
        || case when o.order_type = 'pickup' then 'please pay in cash when you pick up.' else 'please prepare cash.' end);
  else
    update public.orders set status = 'awaiting_payment', updated_at = now() where id = p_order returning * into o;
    perform public.chat_bot_post2(p_order,
      '💳 최종 금액 ₱' || o.total || '을 입금 부탁드립니다. 주문 화면에서 계좌를 확인하고 영수증을 올려주세요. 입금이 확인되면 바로 조리를 시작합니다!',
      '💳 Please send ₱' || o.total || ' and upload the receipt on your order page. We start cooking as soon as your payment is confirmed!');
  end if;
  return jsonb_build_object('status', o.status, 'total', o.total);
end $$;

-- 🍳 조리 완료
create or replace function public.admin_cook_done(p_order uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'not_found'; end if;
  if o.status <> 'confirmed' then raise exception 'not_cooking:%', o.status; end if;
  if o.cooked_at is not null then return jsonb_build_object('cooked_at', o.cooked_at); end if;
  update public.orders set cooked_at = now(), updated_at = now() where id = p_order returning * into o;
  if coalesce(o.order_type, 'delivery') <> 'pickup' then
    perform public.chat_bot_post2(p_order,
      '🍳 조리가 끝났어요! 기사님이 배정되면 바로 출발합니다.',
      '🍳 Your food is ready! It goes out as soon as a rider is assigned.');
  end if;
  return jsonb_build_object('cooked_at', o.cooked_at);
end $$;
revoke all on function public.admin_cook_done(uuid) from public, anon;
grant execute on function public.admin_cook_done(uuid) to authenticated;

-- 입금 확인 → 조리 시작 안내 (기존: 배송 출발 · 픽업 준비 · 배달 완료)
create or replace function public.orders_status_notify()
returns trigger language plpgsql security definer set search_path = public as $$
declare s public.shop_settings; v_ko text; v_en text;
begin
  if new.status is not distinct from old.status then return new; end if;
  select * into s from public.shop_settings where id = 1;
  if new.status = 'confirmed' and old.status in ('awaiting_payment', 'receipt_submitted') then
    v_ko := '💰 입금이 확인됐어요! 지금 바로 조리를 시작합니다 👩‍🍳';
    v_en := '💰 Payment confirmed! We are starting to cook now 👩‍🍳';
  elsif new.status = 'delivering' then
    if new.order_type = 'pickup' then v_ko := s.msg_pickup_ready; v_en := s.msg_pickup_ready_en;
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

-- 🛵 기사 배정 안내
create or replace function public.orders_rider_notify()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.rider_id is null or new.rider_id is not distinct from old.rider_id then return new; end if;
  if new.status in ('done', 'cancelled') or coalesce(new.order_type, 'delivery') = 'pickup' then return new; end if;
  perform public.chat_bot_post2(new.id,
    case when old.rider_id is null then '🛵 기사님이 배정됐어요! 곧 출발합니다.' else '🛵 담당 기사님이 바뀌었어요.' end,
    case when old.rider_id is null then '🛵 A rider has been assigned! Leaving soon.' else '🛵 Your rider has changed.' end);
  return new;
end $$;
drop trigger if exists orders_rider_notify on public.orders;
create trigger orders_rider_notify after update of rider_id on public.orders
  for each row execute function public.orders_rider_notify();

-- 📍 배송 도착 안내
create or replace function public.orders_arrive_notify()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.arrived_at is null or old.arrived_at is not null or new.status <> 'delivering' then return new; end if;
  if coalesce(new.order_type, 'delivery') = 'pickup' then return new; end if;
  perform public.chat_bot_post2(new.id,
    '📍 기사님이 도착했어요! 나와서 받아주세요.',
    '📍 Your rider has arrived! Please come out to receive your order.');
  return new;
end $$;
drop trigger if exists orders_arrive_notify on public.orders;
create trigger orders_arrive_notify after update of arrived_at on public.orders
  for each row execute function public.orders_arrive_notify();

revoke execute on function public.orders_rider_notify() from public, anon, authenticated;
revoke execute on function public.orders_arrive_notify() from public, anon, authenticated;

-- 기사 앱: cooked_at 같이 (함수 본문은 그대로, 필드만 추가)
do $$
declare d text := pg_get_functiondef('public.rider_orders()'::regprocedure);
begin
  if position('''cooked_at''' in d) = 0 then
    d := replace(d, '''arrived_at'', o.arrived_at,', '''arrived_at'', o.arrived_at, ''cooked_at'', o.cooked_at,');
    if position('''cooked_at''' in d) = 0 then raise exception 'rider_orders patch point not found'; end if;
    execute d;
  end if;
end $$;
