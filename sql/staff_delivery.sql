-- 🧑‍🍳 직원 직접 배달 (사장님 12/17): 바로 옆 손님은 배달 기사 대신 키친·홀 직원이 가져다줌
-- 기사 목록에서 'Staff' 선택 → orders.staff_delivery = true, rider_id 는 비움
-- · 기사 계정이 아니므로 기사 앱·GPS 알림·기사 배달비(캐시북)·라라무브 안내가 생기지 않음
alter table public.orders add column if not exists staff_delivery boolean not null default false;

create or replace function public.admin_set_staff_delivery(p_order uuid, p_base text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare o public.orders; v_url text;
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'order not found'; end if;
  if o.status in ('done', 'cancelled') then raise exception 'order_closed'; end if;
  if coalesce(o.order_type, 'delivery') = 'pickup' then raise exception 'pickup_order'; end if;
  -- 외부 주문은 원래 우리 추적 링크가 붙어 있음 · 웹 주문은 위치가 없으니 링크도 없음
  v_url := case when o.source = 'external' then public.track_link(p_base, o.id) end;
  update public.orders
     set staff_delivery = true, rider_id = null, rider_assigned_at = null,
         ll_driver_name = null, ll_driver_phone = null, tracking_url = v_url, updated_at = now()
   where id = p_order;
  return jsonb_build_object('staff_delivery', true, 'tracking_url', v_url);
end $$;
revoke all on function public.admin_set_staff_delivery(uuid, text) from public, anon;
grant execute on function public.admin_set_staff_delivery(uuid, text) to authenticated, service_role;

-- 기사를 배정하거나 '배정 안 함'을 고르면 직원 배달 표시는 해제
create or replace function public.admin_assign_rider(p_order uuid, p_rider uuid, p_base text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare o public.orders; v_link text;
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'order not found'; end if;
  if o.status in ('done','cancelled') then raise exception 'order_closed'; end if;
  if coalesce(o.order_type, 'delivery') = 'pickup' then raise exception 'pickup_order'; end if;
  if p_rider is not null and not exists (select 1 from public.riders where user_id = p_rider and active) then
    raise exception 'rider_inactive';
  end if;
  v_link := public.track_link(p_base, o.id);
  update public.orders
     set rider_id = p_rider,
         staff_delivery = false,
         rider_assigned_at = case when p_rider is null then null else now() end,
         -- 우리 추적 링크로 교체 (라라무브 등 다른 링크가 있으면, 기사 배정 시 우리 링크가 우선)
         tracking_url = case when p_rider is not null then v_link
                             when o.tracking_url like '%/track?id=' || o.id::text then null
                             else o.tracking_url end,
         updated_at = now()
   where id = p_order;
  return jsonb_build_object('rider_id', p_rider, 'tracking_url', case when p_rider is null then null else v_link end);
end $$;
