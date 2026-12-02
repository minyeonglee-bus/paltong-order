-- 🤖 AI 채팅 응대 (사장님 12/2) — 주문 사이트 채팅
--   손님 메시지 → (8초 기다렸다가, 그 사이 또 쓰면 마지막 것만) → Edge Function chat-ai → Claude → 답장
--   쉬운 질문(메뉴·가격·품절·영업·배달비·결제·주문 상태)은 바로 답장
--   변경·취소·환불·불만·모르는 것 → "직원에게 전달했어요" + 직원 폰 푸시 + 그 채팅은 2시간 AI 멈춤
--   직원이 채팅에 직접 쓰면 그 채팅은 30분 AI 멈춤 (직원과 AI가 겹치지 않게)
--   ⚙ 설정 → 💬 채팅에서 켜기/끄기 (shop_settings.ai_chat_enabled), AI가 알아야 할 추가 메모 (ai_chat_notes)
--   필요: Supabase Edge Functions → Secrets → ANTHROPIC_API_KEY

alter table public.shop_settings add column if not exists ai_chat_enabled boolean not null default false;
alter table public.shop_settings add column if not exists ai_chat_notes text;
alter table public.chat_threads add column if not exists ai_paused_until timestamptz;
alter table public.chat_messages add column if not exists ai boolean not null default false;
alter table public.shop_secrets add column if not exists ai_hook_secret text;
update public.shop_secrets set ai_hook_secret = encode(extensions.gen_random_bytes(24), 'hex') where id = 1 and ai_hook_secret is null;

create table if not exists public.ai_chat_log (
  id bigserial primary key,
  thread_id uuid,
  msg_id bigint,
  action text,            -- replied · handoff · skipped · error
  reason text,
  model text,
  in_tokens int,
  out_tokens int,
  created_at timestamptz not null default now()
);
alter table public.ai_chat_log enable row level security;
drop policy if exists "admin reads ai log" on public.ai_chat_log;
create policy "admin reads ai log" on public.ai_chat_log for select to authenticated using (public.is_admin());

-- 손님 메시지 → AI 호출
create or replace function public.chat_ai_hook()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_on boolean; v_sec text; v_pause timestamptz;
begin
  if new.sender <> 'cust' then return new; end if;
  select ai_chat_enabled into v_on from public.shop_settings where id = 1;
  if not coalesce(v_on, false) then return new; end if;
  select ai_paused_until into v_pause from public.chat_threads where id = new.thread_id;
  if v_pause is not null and v_pause > now() then return new; end if;
  select ai_hook_secret into v_sec from public.shop_secrets where id = 1;
  begin
    perform net.http_post(
      url := 'https://yzdhcumibflxtqkqvbul.supabase.co/functions/v1/chat-ai',
      body := jsonb_build_object('msg_id', new.id, 'thread_id', new.thread_id),
      headers := jsonb_build_object('Content-Type', 'application/json', 'x-hook-secret', v_sec),
      timeout_milliseconds := 60000);
  exception when others then raise warning 'chat ai hook failed: %', sqlerrm;
  end;
  return new;
end $$;
drop trigger if exists chat_ai_hook on public.chat_messages;
create trigger chat_ai_hook after insert on public.chat_messages
  for each row when (new.sender = 'cust') execute function public.chat_ai_hook();

-- 직원이 직접 답하면 그 채팅은 30분 동안 AI 멈춤
create or replace function public.chat_ai_staff_pause()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  update public.chat_threads set ai_paused_until = greatest(coalesce(ai_paused_until, now()), now() + interval '30 minutes')
   where id = new.thread_id;
  return new;
end $$;
drop trigger if exists chat_ai_staff_pause on public.chat_messages;
create trigger chat_ai_staff_pause after insert on public.chat_messages
  for each row when (new.sender = 'admin') execute function public.chat_ai_staff_pause();

revoke execute on function public.chat_ai_hook() from public, anon, authenticated;
revoke execute on function public.chat_ai_staff_pause() from public, anon, authenticated;
