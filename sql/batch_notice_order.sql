-- 🛵 묶음 배송 안내 순서 고정 (사장님 12/31)
-- 근처 배달과 함께 출발(위치 다름) → 고객님 배달이 시작됐어요 → 곧 도착합니다 → 도착(배달K) → 완료(배달K) → 혜택보기
-- ① 먼저 받는 집도 '시작'·'곧 도착'이 나감 (전에는 먼저 들어온 주문만 봐서, 나중 주문부터 가면 둘 다 빠졌음)
-- ② '곧 도착'은 지금 가까운 한 집만. 먼저 들어온 주문이 남아 있으면 지나가는 길일 수 있어 절반 거리에서만
-- ③ 도착은 배달K가 알려주므로 배달K 주문에는 우리 "기사님이 도착했어요" 생략
-- ④ 배달K 도착(5)·완료(6) 버튼은 우리 안내가 나간 뒤에 누름, 같은 방 안내는 만든 순서대로
do $m$
declare d text; n text;
begin
  -- rider_ping_as: 곧 도착 대상 고르기 + 시작 안내 먼저
  d := replace(pg_get_functiondef('public.rider_ping_as(uuid,double precision,double precision,real,real,real,real)'::regprocedure), E'\r', '');
  if position('batch_notice_order' in d) = 0 then
    n := regexp_replace(d, 'for o in select id from public\.orders\n.*?\n    loop\n', $x$for o in select q.id from (   -- batch_notice_order.sql
                select a.id, a.created_at, public.dist_m(p_lat, p_lng, a.lat, a.lng) dm from public.orders a
                 where a.rider_id = v_uid and a.status = 'delivering' and a.near_notified_at is null and a.arrived_at is null
                   and coalesce(a.order_type, 'delivery') <> 'pickup' and a.lat is not null and a.lng is not null) q
              where q.dm < greatest(50, coalesce(s.near_radius_m, 500))
                  * case when exists (select 1 from public.orders p where p.rider_id = v_uid and p.status = 'delivering'
                                         and (p.created_at, p.id) < (q.created_at, q.id)) then 0.5 else 1 end
                and not exists (select 1 from public.orders p where p.rider_id = v_uid and p.status = 'delivering' and p.id <> q.id
                                  and p.near_notified_at is not null and p.lat is not null and p.lng is not null
                                  and public.dist_m(p_lat, p_lng, p.lat, p.lng) < greatest(50, coalesce(s.near_radius_m, 500)))
              order by q.dm limit 1
    loop
$x$);
    if n = d then raise exception 'ping loop not found'; end if;
    d := n;
    n := replace(d, 'perform public.chat_bot_post2(o.id, s.msg_near,', $x$if exists (select 1 from public.dk_outbox b where b.order_id = o.id and b.body like '🔔 🛵 근처 배달과 함께%')
             or exists (select 1 from public.chat_messages m join public.chat_threads t on t.id = m.thread_id where t.order_id = o.id and m.sender = 'bot' and m.body like '🛵 근처 배달과 함께%') then
            perform public.chat_bot_post2(o.id,   -- 이미 보냈으면 chat_bot_post2 가 건너뜀
              E'🛵 고객님 배달이 시작됐어요!\n기사님이 지금 고객님께 가고 있어요.',
              E'🛵 Your delivery is on its way now!\nThe rider is heading to you now.');
          end if;
          perform public.chat_bot_post2(o.id, s.msg_near,$x$);
    if n = d then raise exception 'ping post not found'; end if;
    execute n;
  end if;

  -- 다음 집 '시작' 안내: '곧 도착' 말은 다음 안내가 하므로 빼고, 근처여도 '곧 도착'을 생략하지 않음
  d := pg_get_functiondef('public.orders_next_stop_notify()'::regprocedure);
  if position('곧 도착하니' in d) > 0 then
    n := replace(replace(d, '가고 있어요. 곧 도착하니 받으실 준비 부탁드립니다. 오래', '가고 있어요. 오래'), 'heading to you. Please get ready to receive your order. Thank', 'heading to you. Thank');
    n := regexp_replace(n, '    -- 이미 근처면.*?    end if;\n', '');
    if position('near_notified_at' in n) > 0 or position('곧 도착하니' in n) > 0 then raise exception 'next stop edit failed'; end if;
    execute n;
  end if;

  -- 도착은 배달K가 알려줌
  d := pg_get_functiondef('public.orders_arrive_notify()'::regprocedure);
  if position('''DK''' in d) = 0 then
    n := replace(d, '  perform public.chat_bot_post2(new.id,', E'  if new.source = ''external'' and new.channel = ''DK'' then return new; end if;   -- 배달K가 도착을 직접 알려줌 (사장님 12/31)\n  perform public.chat_bot_post2(new.id,');
    if n = d then raise exception 'arrive edit failed'; end if;
    execute n;
  end if;

  -- 배달K 도착(5)도 우리 안내가 나간 뒤에
  d := pg_get_functiondef('public.dk_status_report(text,jsonb)'::regprocedure);
  if position('v_target >= 5 and exists' in d) = 0 then
    n := replace(d, 'and not (v_target = 6 and exists', 'and not (v_target >= 5 and exists');
    if n = d then raise exception 'status edit failed'; end if;
    execute n;
  end if;

  -- 같은 방 안내는 만든 순서대로 (앞 안내를 보내는 중이면 최대 3분 기다림)
  d := pg_get_functiondef('public.dk_outbox_take(text)'::regprocedure);
  if position('order by created_at, id limit 3' in d) = 0 then
    n := replace(d, '     order by created_at limit 3', $x$       and not exists (select 1 from public.dk_outbox p where p.dk_ref = dk_outbox.dk_ref and p.id < dk_outbox.id and p.sent_at is null
                         and p.tries < 20 and p.created_at > now() - interval '3 minutes' and p.taken_at >= now() - interval '2 minutes')
     order by created_at, id limit 3$x$);
    if n = d then raise exception 'take edit failed'; end if;
    d := n;
    n := replace(d, 'end) order by created_at)', 'end) order by created_at, id)');
    if n = d then raise exception 'take agg failed'; end if;
    execute n;
  end if;
end $m$;
