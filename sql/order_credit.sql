-- 📒 외상 (사장님 12/16): 결제수단 'credit' — 사장님 비밀번호(가격 비밀번호)가 맞아야만 외상 처리됨.
-- 외상은 돈을 받기 전까지 캐시북 매출에 안 들어가고, 받은 날 받은 결제수단으로 들어감.
alter table public.orders add column if not exists credit_at timestamptz, add column if not exists credit_name text,
  add column if not exists credit_phone text;
alter table public.orders drop constraint if exists orders_payment_check;
alter table public.orders add constraint orders_payment_check check (payment in ('cash', 'gcash', 'maya', 'bank', 'credit'));
create index if not exists orders_credit_idx on public.orders (credit_at) where credit_at is not null;

create or replace function public.cashbook_paid(o public.orders) returns boolean language sql stable as $f$
  select o.order_date >= date '2026-10-09' and o.status <> 'cancelled' and coalesce(o.payment, 'cash') <> 'credit' and (
           o.status = 'done'
           or (coalesce(o.payment, 'cash') <> 'cash' and o.paid_total is not null and o.status in ('confirmed', 'delivering')));
$f$;

-- 외상으로 바꾸는 길은 admin_order_credit 하나뿐 (직접 수정은 막음)
create or replace function public.orders_credit_guard() returns trigger language plpgsql set search_path to 'public' as $f$
begin
  if new.payment = 'credit' and (tg_op = 'INSERT' or old.payment is distinct from 'credit') then
    if coalesce(current_setting('paltong.credit_ok', true), '') <> '1' then raise exception 'credit_pin_required'; end if;
  elsif tg_op = 'UPDATE' and old.payment = 'credit' and new.payment is distinct from 'credit' then
    if new.status = 'done' then new.received_at := coalesce(new.received_at, now());   -- 외상 갚음: 받은 날 매출
    else new.credit_at := null; new.credit_name := null; new.credit_phone := null; end if;                        -- 완료 전에 외상 취소
  end if;
  return new;
end $f$;
drop trigger if exists orders_credit_guard on public.orders;
create trigger orders_credit_guard before insert or update on public.orders for each row execute function public.orders_credit_guard();

create or replace function public.admin_order_credit(p_id uuid, p_pin text, p_name text, p_phone text default null) returns jsonb
 language plpgsql security definer set search_path to 'public' as $f$
declare o public.orders;
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  if not public.price_pin_ok(p_pin) then perform pg_sleep(1); raise exception 'owner_pin_wrong'; end if;
  if length(trim(coalesce(p_name, ''))) not between 1 and 80 then raise exception 'credit_name_required'; end if;
  select * into o from public.orders where id = p_id for update;
  if not found then raise exception 'not found'; end if;
  if o.payment = 'credit' then return to_jsonb(o); end if;
  if o.status not in ('confirmed', 'delivering', 'done') then raise exception 'credit_not_ready'; end if;
  perform set_config('paltong.credit_ok', '1', true);
  update public.orders set payment = 'credit', credit_at = now(), credit_name = trim(p_name), credit_phone = nullif(left(trim(coalesce(p_phone, '')), 40), ''), paid_total = null, split_pay = null,
         received_amount = null, received_method = null, received_diff = null, received_reason = null,
         received_unreported = null, received_at = null, received_by = null, updated_at = now(),
         status = case when o.source = 'dine' then 'done' else o.status end,
         delivered_at = case when o.source = 'dine' then coalesce(o.delivered_at, now()) else o.delivered_at end
   where id = p_id returning * into o;
  perform set_config('paltong.credit_ok', '', true);
  return to_jsonb(o);
end $f$;
revoke all on function public.admin_order_credit(uuid, text, text, text) from public, anon;
grant execute on function public.admin_order_credit(uuid, text, text, text) to authenticated;

-- 다이닝 결제 취소: 외상이었으면 외상도 같이 풀림
create or replace function public.admin_dine_unpay(p_id uuid) returns jsonb
 language plpgsql security definer set search_path to 'public' as $f$
declare o public.orders;
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  select * into o from public.orders where id = p_id for update;
  if not found then raise exception 'not found'; end if;
  if coalesce(o.source, '') <> 'dine' then raise exception 'not_dine'; end if;
  if o.status <> 'done' then return to_jsonb(o); end if;
  if o.order_date <> public.biz_day(now()) then raise exception 'unpay_not_today'; end if;
  perform set_config('paltong.dine_unpay', '1', true);
  update public.orders set status = 'confirmed', paid_total = null, delivered_at = null, split_pay = null,
         payment = case when payment = 'credit' then 'cash' else payment end, credit_at = null, credit_name = null, credit_phone = null,
         received_amount = null, received_method = null, received_diff = null, received_reason = null,
         received_unreported = null, received_at = null, received_by = null, updated_at = now()
   where id = p_id returning * into o;
  perform set_config('paltong.dine_unpay', '', true);
  return to_jsonb(o);
end $f$;
