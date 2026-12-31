-- 🛵 배송 방법(근처 배송 / 라라무브) 질문을 조리완료 → 조리 시작 때로 옮김 (사장님 1/1)
-- 답 읽기는 chat-ai/togetherhelp.ts ("함께 가져다드리려고 하는데 괜찮으실까요" 문구를 찾으므로 그 부분은 바꾸지 말 것)
create or replace function public.together_ask_msg() returns text[]
language sql immutable set search_path = public as $$
  select array[
    E'[배송안내]\n라라무브(외부 배송)는 기사님 예약이 어려워 더 늦어질 수 있어요. 그래서 저희 직원이 근처 배달과 함께 가져다드리려고 하는데 괜찮으실까요? 가는 길에 다른 배달을 먼저 들를 수 있어요.\n\n🛵 근처 배송이 괜찮으시면 → "네"\n🚚 라라무브를 원하시면 → "라라무브"\n\n라고 답해 주세요. 3분 이내로 답변이 없으시면 더 빠른 방법으로 보내드릴게요 🙏',
    E'[Delivery option]\nLalamove (outside courier) may take longer because riders are hard to book, so our staff would like to bring your order together with a nearby delivery. Is that okay? The rider may stop at another delivery first.\n\n🛵 Nearby delivery is okay → reply "Yes"\n🚚 You prefer Lalamove → reply "Lalamove"\n\nIf we do not hear from you within 3 minutes, we will send it the faster way 🙏']
$$;
revoke execute on function public.together_ask_msg() from public, anon, authenticated;

create or replace function public.orders_together_ask() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_dk boolean := new.source = 'external' and new.channel = 'DK'; m text[];
begin
  if new.status <> 'confirmed' or new.cooked_at is not null or new.scheduled_at is not null or new.together_asked_at is not null then return new; end if;
  if tg_op = 'UPDATE' and coalesce(old.status, '') not in ('new', 'accepted', 'awaiting_payment', 'receipt_submitted') then return new; end if;
  if coalesce(new.order_type, 'delivery') = 'pickup' or new.source = 'dine' or new.order_prefix = 'T' then return new; end if;
  if new.source = 'external' and not coalesce(v_dk, false) then return new; end if;
  if new.rider_id is not null or coalesce(new.staff_delivery, false) or public.order_courier_name(new) is not null then return new; end if;
  begin
    m := public.together_ask_msg();
    update public.orders set together_asked_at = now() where id = new.id;
    perform public.chat_bot_post2(new.id, m[1], m[2]);
  exception when others then raise warning 'together ask failed: %', sqlerrm;   -- 질문이 실패해도 조리 시작은 막지 않음
  end;
  return new;
end $$;
revoke execute on function public.orders_together_ask() from public, anon, authenticated;
-- 이름이 orders_wait_notify(조리시간안내) 뒤라서 조리 시간 다음에 나감
create or replace trigger orders_z_together_ask after insert or update of status on public.orders for each row execute function public.orders_together_ask();

create or replace function public.cook_done_msg(o public.orders, p_at timestamptz default now()) returns text[]
language sql stable set search_path = public as $$
  select case
    when o.rider_id is not null or coalesce(o.staff_delivery, false) or public.order_courier_name(o) is not null then
      array['🍳 조리가 끝났어요! 기사님이 배정되면 바로 출발합니다.', '🍳 Your food is ready! It goes out as soon as a rider is assigned.']
    when o.together_asked_at is null then   -- 조리 시작 때 못 물어본 주문만 지금 물어봄
      array[E'🍳 조리가 끝났어요!\n' || (public.together_ask_msg())[1], E'🍳 Your food is ready!\n' || (public.together_ask_msg())[2]]
    when o.together_ok then
      array['🍳 조리가 끝났어요! 저희 직원이 근처 배달과 함께 곧 출발할게요.', '🍳 Your food is ready! Our staff will leave soon together with a nearby delivery.']
    when o.together_ok = false then
      array['🍳 조리가 끝났어요! 라라무브 기사님을 예약하고 있어요. 배정되면 알려드릴게요.', '🍳 Your food is ready! We are booking a Lalamove rider and will let you know once assigned.']
    else array['🍳 조리가 끝났어요! 기사님이 배정되면 바로 출발합니다.', '🍳 Your food is ready! It goes out as soon as a rider is assigned.'] end
$$;

create or replace function public.admin_cook_done(p_order uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare o public.orders; m text[];
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'not_found'; end if;
  if o.status <> 'confirmed' then raise exception 'not_cooking:%', o.status; end if;
  if o.cooked_at is not null then return jsonb_build_object('cooked_at', o.cooked_at); end if;
  m := public.cook_done_msg(o);
  update public.orders set cooked_at = now(), updated_at = now(),
    together_asked_at = case when o.together_asked_at is null and m[1] like '%괜찮으실까요%' and coalesce(order_type, 'delivery') <> 'pickup'
                              and (source is distinct from 'external' or channel = 'DK') then now() else together_asked_at end
   where id = p_order returning * into o;
  if coalesce(o.order_type, 'delivery') <> 'pickup' then
    perform public.chat_bot_post2(p_order, m[1], m[2]);
  end if;
  return jsonb_build_object('cooked_at', o.cooked_at);
end $$;

do $m$
declare d text := pg_get_functiondef('public.together_timeout_run()'::regprocedure); n text;
begin
  n := replace(d, '더 빠른 방법으로 바로 보내세요 · No reply in 3 min, send it the faster way now', '음식이 나오면 가장 빠른 방법으로 보내세요 · No reply in 3 min. When food is ready, send it the fastest way');
  if n <> d then execute n; end if;
end $m$;
