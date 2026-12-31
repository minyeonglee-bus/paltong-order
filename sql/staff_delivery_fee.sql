-- 🛵 직원 배달비: staff_delivery_fees 에 적어 둔 주문(직원·금액)이 완료되면 현금장부에 배달비 자동 기록 (사장님 12/31, DK-16)
-- 라이더 배달비(orders_rider_fee_auto)와 같은 장부 함수 order_rider_fee_sync 사용 → 같은 주문은 한 번만 기록. 적어 두지 않은 직원 배달은 지금까지처럼 지급 없음
create table if not exists public.staff_delivery_fees (
  order_id uuid primary key references public.orders(id) on delete cascade,
  staff_name text not null,
  amount int not null check (amount > 0 and amount <= 1000),
  created_at timestamptz not null default now(),
  sent_at timestamptz
);
alter table public.staff_delivery_fees enable row level security;
revoke all on public.staff_delivery_fees from anon, authenticated;

create or replace function public.orders_staff_fee_auto() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
declare f public.staff_delivery_fees; l public.cashbook_link;
begin
  if new.status <> 'done' or old.status is not distinct from 'done' or not coalesce(new.staff_delivery, false) or new.rider_id is not null then return new; end if;
  begin
    select * into f from public.staff_delivery_fees where order_id = new.id and sent_at is null;
    if not found then return new; end if;
    select * into l from public.cashbook_link where id = 1;
    if not found then return new; end if;
    perform net.http_post(url := l.url || '/rest/v1/rpc/order_rider_fee_sync',
      body := jsonb_build_object('p_token', l.token, 'p_order', new.id, 'p_code', new.order_prefix || '-' || new.order_no, 'p_phone', null, 'p_name', f.staff_name,
        'p_amount', f.amount, 'p_details', case when new.channel = 'DK' then 'DeliveryK' when new.source = 'web' then 'Web Order' else coalesce(new.channel, new.source) end
          || ' · staff delivery · fee ₱' || coalesce(new.delivery_fee, 0) || ' (auto)',
        'p_done_at', coalesce(new.delivered_at, now())),
      params := '{}'::jsonb,
      headers := jsonb_build_object('Content-Type', 'application/json', 'apikey', l.apikey, 'Authorization', 'Bearer ' || l.apikey),
      timeout_milliseconds := 15000);
    update public.staff_delivery_fees set sent_at = now() where order_id = new.id;
  exception when others then raise warning 'staff fee push failed: %', sqlerrm;
  end;
  return new;
end $$;
revoke execute on function public.orders_staff_fee_auto() from public, anon, authenticated;
create or replace trigger orders_staff_fee_auto after update of status on public.orders
  for each row execute function public.orders_staff_fee_auto();
