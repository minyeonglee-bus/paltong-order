-- 📦 배달K 방에서 "받으셨을까요?" → 손님이 "네/받았습니다" 하면 한 번 보낼 문구 (사장님 12/30, chat-ai receivedhelp.ts)
create table if not exists public.dk_received_replies (
  ref text primary key,
  body text not null,
  expires_at timestamptz not null default now() + interval '24 hours',
  used_at timestamptz,
  created_at timestamptz not null default now()
);
alter table public.dk_received_replies enable row level security;   -- 정책 없음: 서버(service role)만 읽고 씀
revoke all on public.dk_received_replies from anon, authenticated;
