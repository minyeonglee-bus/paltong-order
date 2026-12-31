-- 🤝 (사장님 12/31) ① 묶음 배송에서 첫 번째로 받는 집에는 "근처 배달과 함께 출발" 안내를 안 보냄
--    첫 번째 = 가게에서 가장 가까운 집 (12/14~12/31 묶음 17번 중 15번이 실제로 그랬음, 먼저 들어온 순서는 6번)
-- ② 조리완료 안내에서 "직원이 근처 배달과 함께 가져다드려도 괜찮은지" 묻고, 답은 chat-ai(togetherhelp.ts) → together_answer 로 주문에 표시
alter table public.orders add column if not exists together_asked_at timestamptz;
alter table public.orders add column if not exists together_ok boolean;   -- null = 아직 답 없음

create or replace function public.order_bot_sent(p_order uuid, p_head text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.dk_outbox where order_id = p_order and body like '🔔 ' || p_head || '%')
      or exists (select 1 from public.chat_messages m join public.chat_threads t on t.id = m.thread_id where t.order_id = p_order and m.sender = 'bot' and m.body like p_head || '%')
$$;
revoke execute on function public.order_bot_sent(uuid, text) from public, anon, authenticated;

create or replace function public.orders_together_notify() returns trigger
language plpgsql security definer set search_path = public as $$
declare x record; n int; v_first uuid;
begin
  if new.status <> 'delivering' or old.status is not distinct from 'delivering' or new.rider_id is null or coalesce(new.order_type, 'delivery') = 'pickup' then return new; end if;
  begin
    select count(*) into n from public.orders
     where rider_id = new.rider_id and id <> new.id and status = 'delivering' and arrived_at is null
       and coalesce(order_type, 'delivery') <> 'pickup' and picked_up_at > now() - interval '2 hours';
    if n = 0 then return new; end if;
    -- 첫 번째로 받을 집(가게에서 가장 가까운 집)은 빼고 보냄 (사장님 12/31)
    select o.id into v_first from public.orders o, public.shop_settings s
     where s.id = 1 and o.rider_id = new.rider_id and o.status = 'delivering' and o.arrived_at is null and coalesce(o.order_type, 'delivery') <> 'pickup'
     order by public.dist_m(s.store_lat, s.store_lng, o.lat, o.lng) nulls last, o.created_at, o.id limit 1;
    for x in select id from public.orders
      where rider_id = new.rider_id and status = 'delivering' and arrived_at is null and coalesce(order_type, 'delivery') <> 'pickup'
        and id <> v_first and (id = new.id or picked_up_at > now() - interval '15 minutes') order by created_at, id
    loop
      perform public.chat_bot_post2(x.id,
        E'🛵 근처 배달과 함께 출발했어요!\n기사님이 고객님 음식과 근처 주문을 같이 가지고 출발해서 순서대로 배달하고 있어요. 지도에 다른 곳으로 가는 것처럼 보일 수 있으니 조금만 기다려 주세요. 감사합니다 🙏',
        E'🛵 Your order left together with other nearby deliveries!\nThe rider is carrying your food and nearby orders, and is delivering them one by one. The map may show the rider going somewhere else first. Thank you for waiting 🙏');
    end loop;
  exception when others then raise warning 'together notify failed: %', sqlerrm;   -- 안내가 실패해도 출발은 막지 않음
  end;
  return new;
end $$;

-- '곧 도착' 절반 거리는 "근처 배달과 함께" 안내만 받고 아직 차례가 아닌 집에만 (첫 번째 집은 평소 거리)
do $m$
declare d text := pg_get_functiondef('public.rider_ping_as(uuid,double precision,double precision,real,real,real,real)'::regprocedure); n text;
begin
  if position('order_bot_sent' in d) > 0 then return; end if;
  n := regexp_replace(d, 'case when exists \(select 1 from public\.orders p where p\.rider_id = v_uid and p\.status = ''delivering''\s+and \(p\.created_at, p\.id\) < \(q\.created_at, q\.id\)\) then',
    $x$case when public.order_bot_sent(q.id, '🛵 근처 배달과 함께') and not public.order_bot_sent(q.id, '🛵 고객님 배달이 시작됐어요!')
                                         and exists (select 1 from public.orders p where p.rider_id = v_uid and p.status = 'delivering' and p.id <> q.id) then$x$);
  if n = d then raise exception 'ping edit failed'; end if;
  execute n;
end $m$;

create or replace function public.cook_done_msg(o public.orders, p_at timestamptz default now()) returns text[]
language sql stable set search_path = public as $$
  select case
    -- 🤝 기사가 아직 없는 주문만 물어봄. 우리 기사·직원 배달·라라무브가 이미 정해졌으면 평소 문구
    when o.rider_id is null and not coalesce(o.staff_delivery, false) and public.order_courier_name(o) is null then array[
      E'🍳 조리가 끝났어요!\n지금 외부 배송업체로 보내면 기사님 예약이 어려워 더 늦어질 수 있어요. 그래서 저희 직원이 근처 배달과 함께 가져다드리려고 하는데 괜찮으실까요? 가는 길에 다른 배달을 먼저 들를 수 있어요.\n괜찮으시면 "네", 외부 배송을 원하시면 "아니요"라고 답해 주세요 🙏',
      E'🍳 Your food is ready!\nAn outside courier may take longer right now, so our staff would like to bring your order together with a nearby delivery. Is that okay? The rider may stop at another delivery first.\nPlease reply "Yes" if it is okay, or "No" if you prefer an outside courier 🙏']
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
    together_asked_at = case when m[1] like '%괜찮으실까요%' and coalesce(order_type, 'delivery') <> 'pickup'
                              and (source is distinct from 'external' or channel = 'DK') then now() end
   where id = p_order returning * into o;
  if coalesce(o.order_type, 'delivery') <> 'pickup' then
    perform public.chat_bot_post2(p_order, m[1], m[2]);
  end if;
  return jsonb_build_object('cooked_at', o.cooked_at);
end $$;

create or replace function public.together_answer(p_order uuid, p_yes boolean, p_text text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  update public.orders set together_ok = p_yes, updated_at = now()
   where id = p_order and together_ok is null and together_asked_at is not null and status in ('confirmed', 'delivering') returning * into o;
  if not found then return jsonb_build_object('ok', false); end if;
  begin
    perform public.push_send(case when p_yes then '✅ 같이 배송 OK · ' else '🚚 외부배송 원함 · ' end || o.order_prefix || '-' || o.order_no,
      '손님: ' || left(coalesce(p_text, ''), 80) || case when p_yes then ' — 근처 배달과 같이 보내세요 · OK to deliver with nearby orders' else ' — 외부배송으로 예약하세요 · Customer wants an outside courier' end,
      'tgt-' || o.id, 'msg');
  exception when others then null; end;
  return jsonb_build_object('ok', true, 'moved', o.rider_id is not null or coalesce(o.staff_delivery, false) or o.status = 'delivering');
end $$;
revoke execute on function public.together_answer(uuid, boolean, text) from public, anon, authenticated;
grant execute on function public.together_answer(uuid, boolean, text) to service_role;
