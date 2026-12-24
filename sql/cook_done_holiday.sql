-- 🎄 조리완료 안내 — 1/1 오전 8시까지 "기사 배정 중 · 연말연시라 외부 기사 예약이 어렵다 · 배정되면 알려드린다" (사장님 12/25)
-- 2027-01-01 08:00 (마닐라)부터 자동으로 평소 문구. 우리 기사·직원 배달·라라무브가 이미 정해진 주문도 평소 문구.
-- 배정 뒤 안내는 orders_rider_notify(우리 기사) · order_courier_post(라라무브·그랩)가 보냄
create or replace function public.cook_done_msg(o public.orders, p_at timestamptz default now()) returns text[]
language sql stable set search_path = public as $$
  select case
    when p_at < timestamptz '2027-01-01 08:00+08' and o.rider_id is null and not coalesce(o.staff_delivery, false) and public.order_courier_name(o) is null then array[
      E'🍳 조리가 끝났어요! 지금 기사님을 배정하고 있어요 🛵\n크리스마스·연말연시 기간이라 외부 기사님 예약이 평소보다 어려워 배정에 시간이 걸릴 수 있어요. 기사님이 배정되면 바로 알려드릴게요. 기다려 주셔서 감사합니다 🙏',
      E'🍳 Your food is ready! We are now looking for a rider 🛵\nDuring the Christmas and New Year season, outside riders are harder to book, so this may take a little longer than usual. We will let you know as soon as a rider is assigned. Thank you for waiting 🙏']
    else array['🍳 조리가 끝났어요! 기사님이 배정되면 바로 출발합니다.', '🍳 Your food is ready! It goes out as soon as a rider is assigned.'] end
$$;
revoke execute on function public.cook_done_msg(public.orders, timestamptz) from public, anon, authenticated;

create or replace function public.admin_cook_done(p_order uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'not_found'; end if;
  if o.status <> 'confirmed' then raise exception 'not_cooking:%', o.status; end if;
  if o.cooked_at is not null then return jsonb_build_object('cooked_at', o.cooked_at); end if;
  update public.orders set cooked_at = now(), updated_at = now() where id = p_order returning * into o;
  if coalesce(o.order_type, 'delivery') <> 'pickup' then
    perform public.chat_bot_post2(p_order, (public.cook_done_msg(o))[1], (public.cook_done_msg(o))[2]);
  end if;
  return jsonb_build_object('cooked_at', o.cooked_at);
end $$;
