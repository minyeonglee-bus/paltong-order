-- 7:50~8:00 주문 중지: 2027-01-02(00시 마감 시작)부터 없음 (사장님 2026-12-23)
-- 채팅 AI는 shop_settings.ai_chat_notes 에 같은 안내를 넣어 둠 (chat-ai 함수 원본도 고쳤고, 다음 배포 때 반영)
create or replace function public.in_closing_window(p_at timestamptz default now()) returns boolean language sql stable as $$
  select (p_at at time zone 'Asia/Manila')::date < public.midnight_from()
     and (p_at at time zone 'Asia/Manila')::time >= time '07:50'
     and (p_at at time zone 'Asia/Manila')::time <  time '08:00';
$$;
