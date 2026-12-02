-- ⏱ 배달K 채팅 2분 넘게 답 없음 알림 + 🔌 배달K 연결 끊김 알림 (사장님 12/3)
-- 1) 확장 프로그램(DK 연결 1.5.1)이 채팅 목록에서 손님 메시지가 2분 넘게 그대로면 dk_chat_unanswered 호출 → 직원 폰 푸시
-- 2) 확장 프로그램이 15초마다 dk_outbox_take 를 부르며 last_bot_at 갱신. 3분 넘게 안 오면 (PC 꺼짐·탭 닫힘) 1분 cron 이 푸시 1번
alter table public.dk_inbox_cfg add column if not exists last_bot_at timestamptz;
alter table public.dk_inbox_cfg add column if not exists link_alerted_at timestamptz;

create or replace function public.dk_chat_unanswered(p_key text, p_ref text, p_name text, p_text text) returns void
language plpgsql security definer set search_path = public as $$
declare v_key text;
begin
  select key into v_key from public.dk_inbox_cfg where id = 1;
  if v_key is null or p_key is distinct from v_key then raise exception 'bad_key'; end if;
  begin
    perform public.push_send('⏱ 배달K 채팅 2분째 답장 없음 · No reply 2 min',
      '#' || coalesce(p_ref, '') || ' ' || coalesce(p_name, '') || ': ' || left(coalesce(p_text, ''), 70) || ' — 바로 직접 답해 주세요 · Please reply now',
      'dkwait-' || coalesce(p_ref, ''), 'msg');
  exception when others then null; end;
end $$;
grant execute on function public.dk_chat_unanswered(text, text, text, text) to anon, authenticated;

-- 12/3 수정: 1.5.1 이상(last_bot_at 15초마다)은 3분, 그 전 버전(5분 ping = last_seen)은 12분 기준 — 계속 끊김 알림 오던 문제
-- (배달K 상태 변경 실패 알림 부분은 DB에서 따로 추가된 것 그대로 유지)
create or replace function public.dk_link_watch() returns void
language plpgsql security definer set search_path = public as $$
declare c public.dk_inbox_cfg; v_last timestamptz; v_limit interval; r record;
begin
  select * into c from public.dk_inbox_cfg where id = 1;
  if c.last_bot_at is not null and c.last_bot_at > now() - interval '1 day' then
    v_last := c.last_bot_at; v_limit := interval '3 minutes';
  else
    v_last := c.last_seen; v_limit := interval '12 minutes';
  end if;
  if v_last is not null and v_last < now() - v_limit
     and (c.link_alerted_at is null or c.link_alerted_at < v_last) then
    update public.dk_inbox_cfg set link_alerted_at = now() where id = 1;
    begin
      perform public.push_send('🔌 배달K 연결 끊김 · DeliveryK link down',
        '마지막 연결 ' || to_char(v_last at time zone 'Asia/Manila', 'HH24:MI') ||
        ' — 매장 PC 크롬의 배달K 탭·컴퓨터를 확인하세요. 그동안 배달K 상태·채팅은 직접 바꿔 주세요 · Check the store PC / DeliveryK tab; update DK status & chats by hand',
        'dklink', 'msg');
    exception when others then null; end;
  end if;

  -- delayed push-failure alerts
  for r in
    select s.dk_id, o.order_no, s.push_error, s.dk_level, public.dk_target_level(o, s.pickup) tgt
      from public.dk_order_sync s join public.orders o on o.id = s.order_id
     where s.push_error is not null and s.push_tried_at < now() - interval '3 minutes'
       and s.push_tried_at > now() - interval '6 hours'
       and not s.dk_gone and coalesce(s.alerted, '') not like '%push%'
       and o.status <> 'cancelled'
  loop
    if r.tgt is not null and coalesce(r.dk_level, 0) < r.tgt then
      begin perform public.push_send('⚠️ 배달K 상태 변경 실패 #' || r.dk_id,
        'DK-' || r.order_no || ' — 배달K에서 직접 상태를 바꿔 주세요 · Please change it in DeliveryK (' || coalesce(r.push_error, '') || ')',
        'dkp-' || r.dk_id, 'order');
      exception when others then null; end;
      update public.dk_order_sync set alerted = coalesce(alerted, '') || ' push' where dk_id = r.dk_id;
    end if;
  end loop;
end $$;
