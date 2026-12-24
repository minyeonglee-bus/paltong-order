-- 🍳 조리 시작 때 예상 시간 자동 안내 (사장님 12/24 "조리 시작 시 무조건")
-- 배달K·웹 배달 주문이 조리중(confirmed)이 되는 순간 손님 채팅에 한 번 보냄 (직원 버튼·입금 확인·배달K 동기화 모두)
-- 앞에서 조리 중인 주문 0개 = 20~30분 · 1개 = 40분 · 2개 = 50분 · 그 뒤로 1개마다 +10분
--   ※ 세는 방법·시간은 chat-ai 의 cookingAhead / busyReply (staffroom.ts) 와 같아야 함 — 바꿀 때 같이 바꾸기
-- 제외: 픽업·매장 테이블·예약 주문, 전화 등 채팅이 없는 주문. 첫 줄이 늘 같아서 chat_bot_post2 가 주문당 한 번만 보냄
create or replace function public.orders_cook_eta_notify() returns trigger
language plpgsql security definer set search_path = public as $$
declare n int; v_ko text; v_en text; v_dk boolean := new.source = 'external' and new.channel = 'DK';
begin
  if new.status <> 'confirmed' or new.cooked_at is not null or new.scheduled_at is not null then return new; end if;
  if tg_op = 'UPDATE' and coalesce(old.status, '') not in ('new', 'accepted', 'awaiting_payment', 'receipt_submitted') then return new; end if;
  if coalesce(new.order_type, 'delivery') = 'pickup' or new.source = 'dine' or new.order_prefix = 'T' then return new; end if;
  if new.source = 'external' and not coalesce(v_dk, false) then return new; end if;
  begin
    select count(*) into n from public.orders
     where status = 'confirmed' and cooked_at is null and order_prefix <> 'T'
       and created_at > now() - interval '3 hours' and created_at < new.created_at and id <> new.id;
    if n = 0 then
      v_ko := '20~30분 정도 걸릴 것 같아요. 기다려 주셔서 감사합니다 🙏';
      v_en := 'It should take about 20–30 minutes. Thank you for waiting 🙏';
    else
      v_ko := format('현재 앞에 주문이 %s개 있어요. %s분 정도 걸릴 것 같아요. 최대한 빨리 조리 후 보내드릴게요. 기다려 주셔서 감사합니다 🙏', n, 30 + 10 * n);
      v_en := format('There %s ahead of yours right now, so it should take about %s minutes. We''ll cook and send it out as fast as we can. Thank you for waiting 🙏',
                     case when n = 1 then 'is 1 order' else 'are ' || n || ' orders' end, 30 + 10 * n);
    end if;
    -- 웹 손님은 "조리를 시작했습니다" 안내가 따로 나가므로 시간만
    perform public.chat_bot_post2(new.id,
      case when v_dk then '🍳 조리를 시작했어요!' else '⏱ 예상 시간 안내' end || E'\n' || v_ko,
      case when v_dk then '🍳 We started cooking!' else '⏱ Estimated time' end || E'\n' || v_en);
  exception when others then raise warning 'cook eta notify failed: %', sqlerrm;   -- 안내가 실패해도 조리 시작은 막지 않음
  end;
  return new;
end $$;
revoke execute on function public.orders_cook_eta_notify() from public, anon, authenticated;

drop trigger if exists orders_wait_notify on public.orders;
create trigger orders_wait_notify after insert or update of status on public.orders
  for each row execute function public.orders_cook_eta_notify();
