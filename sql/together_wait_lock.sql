-- 🔒 같이 배송 답("네/아니요") 전에는 포스에서 기사 배정·직원 배달·출발 막기 — 오늘 영업만, 1/1 오전 8시(마닐라)에 자동 해제 (사장님 12/31)
-- 사장 비밀번호로 직접 답 입력 가능 (손님이 답 안 하거나 전화로 답한 경우). 배달K 자동 맞춤(로그인 없는 호출)과 취소는 막지 않음
create or replace function public.orders_together_wait() returns trigger
language plpgsql set search_path = public as $$
begin
  if now() < timestamptz '2027-01-01 08:00+08' and auth.uid() is not null and old.status = 'confirmed'
     and old.together_asked_at is not null and new.together_ok is null
     and ((new.rider_id is not null and new.rider_id is distinct from old.rider_id)
       or (coalesce(new.staff_delivery, false) and not coalesce(old.staff_delivery, false))
       or new.status in ('delivering', 'done')) then
    raise exception 'together_wait';
  end if;
  return new;
end $$;
revoke execute on function public.orders_together_wait() from public, anon, authenticated;
create or replace trigger orders_a_together_wait before update on public.orders for each row execute function public.orders_together_wait();

create or replace function public.admin_together_set(p_order uuid, p_yes boolean, p_pin text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  if not public.price_pin_ok(p_pin) then perform pg_sleep(1); raise exception 'price_pin_wrong'; end if;
  if p_yes is null then raise exception 'bad_answer'; end if;
  update public.orders set together_ok = p_yes, updated_at = now() where id = p_order and together_asked_at is not null and status = 'confirmed';
  if not found then raise exception 'not_found'; end if;
  return jsonb_build_object('ok', true);
end $$;
revoke execute on function public.admin_together_set(uuid, boolean, text) from public, anon;
grant execute on function public.admin_together_set(uuid, boolean, text) to authenticated;
