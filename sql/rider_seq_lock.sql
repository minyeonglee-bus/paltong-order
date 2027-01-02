-- 🔒 기사 주문순 배달 잠금 (사장님 2027-01-02) — 안내만 하던 것을 실제로 막음
-- 출발: 같은 기사의 먼저 들어온 주문이 조리완료인데 아직 출발 전이면 뒤 주문 출발 불가 (앞 주문이 조리 중이면 허용)
-- 도착·완료: 같은 기사의 먼저 들어온 배달이 아직 '도착' 전이면 뒤 주문 도착·완료 불가 (앞 손님이 안 나오면 도착만 눌러도 다음이 열림)
-- 관리자 강제 처리(admin_rider_force)와 기사 본인이 아닌 변경은 그대로 통과
create or replace function public.orders_rider_seq_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare v text;
begin
  if new.rider_id is null or auth.uid() is distinct from new.rider_id or coalesce(new.order_type, 'delivery') = 'pickup' then return new; end if;
  if coalesce(current_setting('paltong.rider_force', true), '') = '1' then return new; end if;
  if new.status = 'delivering' and old.status = 'confirmed' then
    select o.order_prefix || '-' || o.order_no into v from public.orders o
     where o.rider_id = new.rider_id and o.id <> new.id and o.status = 'confirmed' and o.cooked_at is not null
       and coalesce(o.order_type, 'delivery') <> 'pickup' and (o.created_at, o.id) < (new.created_at, new.id)
     order by o.created_at, o.id limit 1;
    if v is not null then raise exception 'seq_pickup:% — Pick up % first (order time)', v, v; end if;
  elsif old.status = 'delivering' and old.arrived_at is null and (new.arrived_at is not null or new.status = 'done') then
    select o.order_prefix || '-' || o.order_no into v from public.orders o
     where o.rider_id = new.rider_id and o.id <> new.id and o.status = 'delivering' and o.arrived_at is null
       and coalesce(o.order_type, 'delivery') <> 'pickup' and (o.created_at, o.id) < (new.created_at, new.id)
     order by o.created_at, o.id limit 1;
    if v is not null then raise exception 'seq_first:% — Deliver % first (order time)', v, v; end if;
  end if;
  return new;
end $$;
revoke execute on function public.orders_rider_seq_guard() from public, anon, authenticated;
drop trigger if exists orders_rider_seq_guard on public.orders;
create trigger orders_rider_seq_guard before update on public.orders for each row execute function public.orders_rider_seq_guard();
