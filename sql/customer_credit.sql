-- 🎟 약속한 손님 할인 잔액 (사장님 1/3): 다음 주문부터 음식값에서 잔액이 0 이 될 때까지 자동 공제 + 첫 주문 1번 서비스 메뉴 자동 추가
-- 전화번호(뒤 10자리)로 알아봄 · 웹·배달K 공통 · 매장 테이블 제외 · 할인되는 주문은 무료배달 (잔액에서 안 뺌, 기사 배달료는 원래 배달비 기준) · 취소/삭제되면 잔액·서비스 자동 복구
-- 손님에게는 할인 금액만 안내하고 서비스 이야기는 하지 않음. 전화번호는 공개 저장소에 적지 않음 (DB 에만 등록)
create table if not exists public.customer_credits (
  id bigserial primary key,
  phone10 text not null,
  amount int not null check (amount > 0),
  msg_ko text not null,                 -- 손님 안내 첫 줄
  msg_en text not null,
  services jsonb not null default '[]', -- 첫 주문에 한 번 넣는 ₱0 메뉴
  services_order_id uuid references public.orders(id) on delete set null deferrable initially deferred,
  note text,
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create table if not exists public.customer_credit_uses (
  order_id uuid primary key references public.orders(id) on delete cascade deferrable initially deferred,
  credit_id bigint not null references public.customer_credits(id) on delete cascade,
  amount int not null default 0 check (amount >= 0),
  orig_fee int,                         -- 무료로 바꾸기 전 배달비 (기사 배달료 계산용)
  updated_at timestamptz not null default now()
);
create index if not exists customer_credit_uses_credit on public.customer_credit_uses(credit_id);
alter table public.customer_credits enable row level security;
alter table public.customer_credit_uses enable row level security;
revoke all on public.customer_credits, public.customer_credit_uses from anon, authenticated;

create or replace function public.orders_customer_credit() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  c_title constant text := '이전 주문 할인 Previous order credit';
  c public.customer_credits; u public.customer_credit_uses; v_left int; v_amt int; v_svc boolean := false;
begin
  if tg_op = 'INSERT' then
    if coalesce(new.source, 'web') = 'dine' or new.status = 'cancelled' or public.phone10(new.cust_phone) is null then return new; end if;
    -- 다른 할인·쿠폰이 이미 있는 주문은 건드리지 않고 다음 주문으로 넘김
    if coalesce(new.discount, 0) > 0 or new.coupon_id is not null or new.coupon_code is not null or coalesce(cardinality(new.coupon_ids), 0) > 0 then return new; end if;
    select * into c from public.customer_credits k
     where k.active and k.phone10 = public.phone10(new.cust_phone)
       and ((k.services_order_id is null and jsonb_array_length(k.services) > 0)
         or k.amount > (select coalesce(sum(x.amount), 0) from public.customer_credit_uses x where x.credit_id = k.id))
     order by k.id limit 1 for update;
    if not found then return new; end if;
    v_left := c.amount - (select coalesce(sum(x.amount), 0) from public.customer_credit_uses x where x.credit_id = c.id);
    v_amt := greatest(0, least(v_left, coalesce(new.subtotal, 0) - coalesce(new.store_discount, 0)));
    insert into public.customer_credit_uses(order_id, credit_id, amount, orig_fee) values (new.id, c.id, v_amt, case when v_amt > 0 then nullif(new.delivery_fee, 0) end);
    if v_amt > 0 and new.delivery_fee > 0 then new.delivery_fee := 0; end if;   -- 할인되는 동안 무료배달 (사장님 1/3)
    if v_amt > 0 then
      new.discount := v_amt; new.coupon_title := c_title;
      if new.source = 'external' then
        new.memo := concat_ws(' / ', nullif(new.memo, ''), '🎟 할인 적용됨: 배달K 금액 말고 여기 합계만 받기 / DISCOUNT APPLIED: collect only OUR total, not the DK amount');
      end if;
    end if;
    if c.services_order_id is null and jsonb_array_length(c.services) > 0 then
      update public.customer_credits set services_order_id = new.id where id = c.id;
      new.items := new.items || c.services; v_svc := true;
    end if;
    begin
      perform public.push_send('🎟 약속한 손님 주문 · Promised discount',
        '끝번호 ' || right(c.phone10, 4) || ' · -₱' || to_char(v_amt, 'FM999,999') || ' · 남은 할인 left ₱' || to_char(v_left - v_amt, 'FM999,999')
          || case when v_amt > 0 then ' · 🛵 무료배달 free delivery' else '' end || case when v_svc then ' · 🎁 서비스 자동 추가됨, 손님에게 서비스 말하지 않기 · Free items added, do not mention them to the customer' else '' end,
        'credit-' || new.id, 'order');
    exception when others then null; end;
    return new;
  end if;

  if new.status = 'done' or old.status = 'done' then return new; end if;
  select * into u from public.customer_credit_uses where order_id = new.id;
  if not found then return new; end if;
  select * into c from public.customer_credits where id = u.credit_id for update;

  if new.status = 'cancelled' then   -- 취소 → 잔액·서비스 복구
    update public.customer_credit_uses set amount = 0, updated_at = now() where order_id = new.id and amount <> 0;
    update public.customer_credits set services_order_id = null where id = c.id and services_order_id = new.id;
    return new;
  end if;

  -- 등록 직후 화면이 메뉴를 다시 저장하면서 서비스가 지워지는 것 방지 (2분 뒤부터는 직원이 뺄 수 있음)
  if c.services_order_id = new.id and new.items is distinct from old.items and new.created_at > now() - interval '2 minutes'
     and not exists (select 1 from jsonb_array_elements(new.items) e where e->>'promo' = 'credit_svc') then
    new.items := new.items || c.services;
  end if;

  v_left := c.amount - (select coalesce(sum(x.amount), 0) from public.customer_credit_uses x where x.credit_id = c.id and x.order_id <> new.id);
  -- 팁만 저장해도 할인 창이 이름을 'DC' 로 바꿈 → 금액이 같으면 이름 유지
  if old.coupon_title = c_title and new.coupon_title = 'DC' and new.discount = old.discount then new.coupon_title := c_title; end if;
  if new.coupon_title is distinct from c_title then   -- 직원이 할인을 없애거나 직접 고침 → 실제로 빼 준 만큼만 잔액에서 차감
    v_amt := least(v_left, coalesce(new.discount, 0));
  elsif new.items is distinct from old.items or new.subtotal is distinct from old.subtotal
     or new.store_discount is distinct from old.store_discount or old.status = 'cancelled' then   -- 메뉴·포인트가 바뀌면 다시 계산
    v_amt := greatest(0, least(v_left, coalesce(new.subtotal, 0) - coalesce(new.store_discount, 0)));
    new.discount := v_amt;
  else
    v_amt := least(v_left, coalesce(new.discount, 0));
  end if;
  if v_amt > 0 and new.delivery_fee > 0 then   -- 할인되는 동안 무료배달, 원래 배달비는 기억
    u.orig_fee := new.delivery_fee; new.delivery_fee := 0;
  elsif v_amt = 0 and u.orig_fee is not null then   -- 할인이 없어지면 원래 배달비로
    if new.delivery_fee = 0 then new.delivery_fee := u.orig_fee; end if;
    u.orig_fee := null;
  end if;
  update public.customer_credit_uses set amount = v_amt, orig_fee = u.orig_fee, updated_at = now()
   where order_id = new.id and (amount <> v_amt or orig_fee is distinct from u.orig_fee);
  return new;
end $$;
revoke execute on function public.orders_customer_credit() from public, anon, authenticated;
-- 이름순 실행: 가격·행사 계산 뒤, 합계(orders_total_calc) 앞
drop trigger if exists orders_promo_zcredit on public.orders;
create trigger orders_promo_zcredit before insert or update on public.orders
  for each row execute function public.orders_customer_credit();

-- 조리 시작 때 손님에게 할인 안내 (주문당 1번). 총 약속 금액·남은 금액·서비스는 말하지 않음 (사장님 1/3)
create or replace function public.orders_customer_credit_notify() returns trigger
language plpgsql security definer set search_path = public as $$
declare c public.customer_credits; u public.customer_credit_uses;
begin
  if new.status <> 'confirmed' then return null; end if;
  if tg_op = 'UPDATE' and coalesce(old.status, '') not in ('new', 'accepted', 'awaiting_payment', 'receipt_submitted') then return null; end if;
  select * into u from public.customer_credit_uses where order_id = new.id and amount > 0;
  if not found then return null; end if;
  begin
    select * into c from public.customer_credits where id = u.credit_id;
    perform public.chat_bot_post2(new.id,
      c.msg_ko || E'\n이번 주문 할인: -₱' || to_char(u.amount, 'FM999,999'),
      c.msg_en || E'\nDiscount on this order: -₱' || to_char(u.amount, 'FM999,999'));
  exception when others then raise warning 'credit notify failed: %', sqlerrm; end;
  return null;
end $$;
revoke execute on function public.orders_customer_credit_notify() from public, anon, authenticated;
drop trigger if exists orders_wait_notify_zcredit on public.orders;
create trigger orders_wait_notify_zcredit after insert or update of status on public.orders
  for each row execute function public.orders_customer_credit_notify();

-- 🛵 기사 배달료: 할인 손님의 무료배달이어도 원래 배달비 기준으로 지급
alter table public.customer_credit_uses add column if not exists orig_fee int;
do $do$
declare d text := pg_get_functiondef('public.orders_rider_fee_auto'::regproc);
begin
  if position('customer_credit_uses' in d) = 0 then
    d := replace(d, 'public.rider_fee_for(new.delivery_fee, new.cust_addr)',
      'public.rider_fee_for(coalesce((select orig_fee from public.customer_credit_uses where order_id = new.id), new.delivery_fee), new.cust_addr)');
    if position('customer_credit_uses' in d) = 0 then raise exception 'rider fee patch failed'; end if;
    execute d;
  end if;
end $do$;
