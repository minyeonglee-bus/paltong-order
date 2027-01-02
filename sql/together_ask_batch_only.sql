-- 🛵 기사 배정은 조리 시작과 동시에, 손님 안내는 조리완료 뒤에 (사장님 2027-01-02)
-- ① 조리 시작 때 묻던 [배송안내](근처 배송/라라무브) 질문을 없앰
-- ② [배송안내]는 조리완료 뒤, 같은 기사가 아직 출발하지 않은 배달을 2건 이상 맡았을 때만. 첫 번째로 받을 집(먼저 주문한 집)은 제외
-- ③ 조리 중에 배정하면 "기사님이 배정됐어요"·기사 연락처는 보류했다가 조리완료 안내에 같이 보냄
-- 답 읽기는 chat-ai/togetherhelp.ts (together_ask_msg 문구를 찾으므로 문구는 그대로 둠)
-- (트리거는 남기고 아무것도 안 하게 함)
create or replace function public.orders_together_ask() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  return new;
end $$;

create or replace function public.together_ask_run(p_order uuid) returns boolean
language plpgsql security definer set search_path = public as $$
declare o public.orders; v_first uuid; n int; m text[];
begin
  select * into o from public.orders where id = p_order;
  if not found or o.status <> 'confirmed' or o.cooked_at is null or o.rider_id is null or o.together_asked_at is not null then return false; end if;
  if coalesce(o.order_type, 'delivery') = 'pickup' or (o.source = 'external' and o.channel is distinct from 'DK') then return false; end if;
  select count(*), (array_agg(id order by created_at, id))[1] into n, v_first from public.orders
   where rider_id = o.rider_id and status = 'confirmed' and coalesce(order_type, 'delivery') <> 'pickup'
     and created_at > now() - interval '12 hours' and (id = o.id or scheduled_at is null);
  if n < 2 or v_first = o.id then return false; end if;
  m := public.together_ask_msg();
  update public.orders set together_asked_at = now() where id = o.id;
  perform public.chat_bot_post2(o.id, m[1], m[2]);
  return true;
exception when others then raise warning 'together ask failed: %', sqlerrm; return false;   -- 안내가 실패해도 배정·조리완료는 막지 않음
end $$;
revoke execute on function public.together_ask_run(uuid) from public, anon, authenticated;

-- 배달K 손님에게 기사 위치 링크 줄 (이미 보냈으면 빈 줄)
create or replace function public.rider_link_line(o public.orders) returns text[]
language sql stable security definer set search_path = public as $$
  select case when o.source = 'external' and o.channel = 'DK' and o.rider_id is not null and trim(o.tracking_url) ~* 'paltong-order'
                   and not exists (select 1 from public.dk_outbox b where b.order_id = o.id and position(trim(o.tracking_url) in b.body) > 0)
    then array[E'\n📍 배달위치확인\n👉 ' || trim(o.tracking_url) || E'\n출발하면 인터넷 창에 주소 넣고 배달위치 보기',
               E'\n📍 Once your rider leaves, track them live here 👇\n' || trim(o.tracking_url)]
    else array['', ''] end
$$;
revoke execute on function public.rider_link_line(public.orders) from public, anon, authenticated;

create or replace function public.orders_rider_notify() returns trigger
language plpgsql security definer set search_path = public as $$
declare l text[];
begin
  if new.rider_id is null or new.rider_id is not distinct from old.rider_id then return new; end if;
  if new.status in ('done', 'cancelled') or coalesce(new.order_type, 'delivery') = 'pickup' then return new; end if;
  if new.cooked_at is null and new.status <> 'delivering' then return new; end if;   -- 조리 중 배정: 조리완료 안내(admin_cook_done)에 같이 나감
  l := public.rider_link_line(new);
  perform public.chat_bot_post2(new.id,
    case when old.rider_id is null then '🛵 기사님이 배정됐어요! 곧 출발합니다.' else '🛵 담당 기사님이 바뀌었어요.' end || l[1],
    case when old.rider_id is null then '🛵 A rider has been assigned! Leaving soon.' else '🛵 Your rider has changed.' end || l[2]);
  perform public.together_ask_run(new.id);
  return new;
end $$;

create or replace function public.cook_done_msg(o public.orders, p_at timestamptz default now()) returns text[]
language sql stable set search_path = public as $$
  select case
    when o.rider_id is not null then
      array[E'🍳 조리가 끝났어요!\n🛵 기사님이 배정됐어요! 곧 출발합니다.', E'🍳 Your food is ready!\n🛵 A rider has been assigned! Leaving soon.']
    when coalesce(o.staff_delivery, false) then
      array['🍳 조리가 끝났어요! 매장 직원이 곧 출발합니다.', '🍳 Your food is ready! Our store staff will leave soon.']
    else array['🍳 조리가 끝났어요! 기사님이 배정되면 바로 출발합니다.', '🍳 Your food is ready! It goes out as soon as a rider is assigned.'] end
$$;

create or replace function public.admin_cook_done(p_order uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare o public.orders; m text[]; l text[];
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'not_found'; end if;
  if o.status <> 'confirmed' then raise exception 'not_cooking:%', o.status; end if;
  if o.cooked_at is not null then return jsonb_build_object('cooked_at', o.cooked_at); end if;
  update public.orders set cooked_at = now(), updated_at = now() where id = p_order returning * into o;
  if coalesce(o.order_type, 'delivery') <> 'pickup' then
    m := public.cook_done_msg(o); l := public.rider_link_line(o);
    perform public.chat_bot_post2(p_order, m[1] || l[1], m[2] || l[2]);
    perform public.together_ask_run(p_order);
  end if;
  return jsonb_build_object('cooked_at', o.cooked_at);
end $$;

-- 조리 중에는 다른 자동 안내(조리지연 등)에 기사 이름·번호 줄을 붙이지 않음
do $m$
declare d text := pg_get_functiondef('public.order_contact_line(uuid)'::regprocedure); n text;
begin
  if position('o.cooked_at is not null' in d) = 0 then
    n := replace(d, 'if o.rider_id is not null then', 'if o.rider_id is not null and (o.cooked_at is not null or o.status in (''delivering'', ''done'')) then');
    if n = d then raise exception 'contact edit failed'; end if;
    execute n;
  end if;
end $m$;

-- 기사앱(설치형 포함): 조리완료 전에는 '픽업·출발' 안 됨
do $m$
declare d text := pg_get_functiondef('public.rider_pickup(uuid)'::regprocedure); n text;
begin
  if position('not_ready:cooking' in d) = 0 then
    n := replace(d, '  update public.orders set status = ''delivering''', E'  if o.cooked_at is null then raise exception ''not_ready:cooking''; end if;\n  update public.orders set status = ''delivering''');
    if n = d then raise exception 'pickup edit failed'; end if;
    execute n;
  end if;
end $m$;
