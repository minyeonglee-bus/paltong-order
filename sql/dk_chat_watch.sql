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

create or replace function public.dk_link_watch() returns void
language plpgsql security definer set search_path = public as $$
declare c public.dk_inbox_cfg;
begin
  select * into c from public.dk_inbox_cfg where id = 1;
  if c.last_bot_at is null or c.last_bot_at > now() - interval '3 minutes' then return; end if;
  if c.link_alerted_at is not null and c.link_alerted_at > c.last_bot_at then return; end if;   -- 이번 끊김은 이미 알림
  update public.dk_inbox_cfg set link_alerted_at = now() where id = 1;
  begin
    perform public.push_send('🔌 배달K 연결 끊김 · DeliveryK link down',
      '매장 PC 크롬의 배달K 탭·컴퓨터를 확인하고, 배달K 채팅은 직접 답해 주세요 · Check the store PC / DeliveryK tab and answer DK chats yourself',
      'dklink', 'msg');
  exception when others then null; end;
end $$;
