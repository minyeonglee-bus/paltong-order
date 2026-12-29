-- 🔁 같은 자동 안내(출발했어요·곧 도착·도착했어요 등)는 한 주문에 한 번만 (사장님 12/13)
-- 배달K(dk_outbox)·웹 주문 채팅(chat_messages) 둘 다: 이 주문에 같은 안내 첫 줄을 이미 보냈으면 다시 안 보냄.
-- 예외: "담당 기사님이 바뀌었어요"는 바뀔 때마다 보냄.
create or replace function public.chat_bot_post2(p_order uuid, p_ko text, p_en text) returns void
language plpgsql security definer set search_path = public as $$
declare c text[]; o public.orders; v_ref text; v_body text; v_head text; th uuid;
begin
  select * into o from public.orders where id = p_order;
  if not found then return; end if;
  v_head := trim(split_part(coalesce(p_ko, ''), E'\n', 1));
  if v_head <> '' and v_head !~ '바뀌었어요' then
    if exists (select 1 from public.dk_outbox where (order_id = p_order or (o.source = 'external' and o.channel = 'DK' and dk_ref = trim(o.cust_name))) and body like '🔔 ' || v_head || '%') then return; end if;
    select id into th from public.chat_threads where order_id = p_order;
    if th is not null and exists (select 1 from public.chat_messages where thread_id = th and sender = 'bot' and body like v_head || '%') then return; end if;
  end if;
  c := public.order_contact_line(p_order);
  if o.source = 'external' then
    if coalesce(o.channel, '') <> 'DK' then return; end if;
    v_ref := coalesce((select dk_id from public.dk_order_sync where order_id = o.id limit 1),
                      substring(coalesce(o.memo, '') from 'DK 주문아이디 ([0-9]+)'),
                      substring(trim(coalesce(o.cust_name, '')) from '^([0-9]{6,})$'));
    if v_ref is null or coalesce(trim(p_ko), '') = '' or p_ko ~ '^\s*(💳|💰)' then return; end if;
    select string_agg(l, E'\n') into v_body from regexp_split_to_table(p_ko || c[1], E'\n') l where l !~ '주문 화면';
    if coalesce(trim(v_body), '') = '' then return; end if;
    insert into public.dk_outbox(dk_ref, order_id, body) values (v_ref, o.id, '🔔 ' || trim(v_body));
    return;
  end if;
  perform public.chat_post_bi(public.chat_order_thread(p_order), 'bot', p_ko || c[1],
    case when coalesce(trim(p_en), '') = '' then p_en else p_en || c[2] end, true);
end $$;
