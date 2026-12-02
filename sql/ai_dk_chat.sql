-- 🤖 배달K 채팅·문의 AI 자동 답장 (사장님 12/2)
--   배달K 확장 프로그램(1.4)이 안 보이는 창에서 배달K 채팅 목록 → 새 손님 메시지가 있는 방을 눌러서 읽고
--   → Edge Function chat-ai (배달K 모드, x-dk-key = dk_inbox_cfg.key) → 답장을 배달K 입력칸에 넣고 전송
--   ⚙ 설정 → 채팅 "배달K에도 AI 자동 답장" (shop_settings.ai_dk_enabled)
alter table public.shop_settings add column if not exists ai_dk_enabled boolean not null default false;
alter table public.ai_chat_log add column if not exists dk_ref text;

-- 배달K 방마다: 마지막으로 처리한 손님 메시지, 직원에게 넘긴 뒤 멈춤 시간
create table if not exists public.ai_dk_state (
  ref text primary key,            -- 배달K 주문번호 / 문의번호
  last_sig text,
  replied_at timestamptz,
  paused_until timestamptz,
  updated_at timestamptz not null default now()
);
alter table public.ai_dk_state enable row level security;
drop policy if exists "admin reads ai dk state" on public.ai_dk_state;
create policy "admin reads ai dk state" on public.ai_dk_state for select to authenticated using (public.is_admin());
-- 배달K AI 답장용 사장님 메모 (배달K 배달비·최소주문 등)
alter table public.shop_settings add column if not exists ai_dk_notes text;
