-- 🎁 약속한 손님의 다음 주문 1번을 ₱0 으로 (사장님 12/29 — DK-19 배달 지연 손님)
-- 전화번호(뒤 10자리)로 알아봄 · 웹·배달K 공통 · 매장 테이블 제외 · 딱 한 번 · 그 주문이 취소되면 다음 주문에 다시 적용
-- 할인 이름에 100% 가 있어 메뉴를 고쳐도 계속 ₱0. 되돌리려면 관리자 화면에서 할인을 0 으로 바꾸면 됨
-- 전화번호는 공개 저장소에 적지 않음 (DB 에만 등록)
create table if not exists public.free_order_promises (
  id bigserial primary key,
  phone10 text not null,
  note text,
  active boolean not null default true,
  used_order_id uuid,
  used_at timestamptz,
  created_at timestamptz not null default now()
);
alter table public.free_order_promises enable row level security;
revoke all on public.free_order_promises from anon, authenticated;

create or replace function public.orders_promo_vipfree() returns trigger
language plpgsql security definer set search_path = public as $$
declare c_label constant text := '사장님 선물 Owner gift 100%'; v_id bigint; v_full int;
begin
  if tg_op = 'INSERT' then
    if coalesce(new.source, 'web') = 'dine' or new.status = 'cancelled' or public.phone10(new.cust_phone) is null then return new; end if;
    update public.free_order_promises set used_order_id = new.id, used_at = now()
     where id = (select id from public.free_order_promises where active and used_order_id is null and phone10 = public.phone10(new.cust_phone)
                  order by id limit 1 for update skip locked)
    returning id into v_id;
    if v_id is null then return new; end if;
    v_full := new.subtotal;
    new.store_discount_label := c_label;
    if coalesce(new.source, 'web') = 'external' then
      new.memo := concat_ws(' / ', nullif(new.memo, ''), '🎁 FREE ORDER — DO NOT COLLECT MONEY / 무료 주문, 돈 받지 마세요');
    end if;
    begin
      perform public.push_send('🎁 약속한 무료 주문 · FREE order ₱0',
        '끝번호 ' || right(public.phone10(new.cust_phone), 4) || ' · 원래 ₱' || to_char(coalesce(v_full, 0), 'FM999,999')
          || ' → ₱0. 돈 받지 말고 먼저 정성껏 · Do not collect money, cook with priority. 이미 결제했으면 사장님께 · If already paid, tell the owner',
        'free-' || new.id, 'order');
    exception when others then null; end;
  elsif new.store_discount_label is distinct from c_label or new.status in ('done', 'cancelled') then
    return new;
  end if;
  new.store_discount := greatest(0, coalesce(new.subtotal, 0) - coalesce(new.discount, 0));
  new.delivery_fee := 0;
  return new;
end $$;
revoke execute on function public.orders_promo_vipfree() from public, anon, authenticated;

-- 이름순 실행: 가격·행사 계산(orders_dk_price, orders_promo_*) 뒤, 합계(orders_total_calc) 앞
drop trigger if exists orders_promo_vipfree on public.orders;
create trigger orders_promo_vipfree before insert or update on public.orders
  for each row execute function public.orders_promo_vipfree();

-- 무료로 쓴 주문이 취소되면 약속을 되살림
create or replace function public.orders_vipfree_release() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'cancelled' and old.status is distinct from 'cancelled' then
    update public.free_order_promises set used_order_id = null, used_at = null where used_order_id = new.id;
  end if;
  return null;
end $$;
revoke execute on function public.orders_vipfree_release() from public, anon, authenticated;
drop trigger if exists orders_vipfree_release on public.orders;
create trigger orders_vipfree_release after update of status on public.orders
  for each row execute function public.orders_vipfree_release();
