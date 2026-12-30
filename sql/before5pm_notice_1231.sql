-- 12/31 오후 5시 전에 들어온 주문(웹·배달K)에 "5시부터 배달·픽업·다이닝" 안내를 주문당 한 번 자동으로 (사장님 12/31 02:42). 17:00 이후엔 저절로 멈춤
create or replace function public.orders_before5_notify() returns trigger
language plpgsql security definer set search_path to 'public' as $f$
declare v_dk boolean := coalesce(new.source, '') = 'external' and coalesce(new.channel, '') = 'DK'; v_ref text;
begin
  if not (now() >= timestamptz '2026-12-31 08:00+08' and now() < timestamptz '2026-12-31 17:00+08') then return null; end if;
  if new.source = 'dine' or new.order_prefix = 'T' or new.status = 'cancelled' or (new.source = 'external' and not v_dk) then return null; end if;
  begin
    -- 07:50~08:00 배달K 주문은 이미 "17:00부터" 안내를 받았으므로 다시 안 보냄
    v_ref := coalesce(substring(coalesce(new.memo, '') from 'DK 주문아이디 ([0-9]+)'), substring(trim(coalesce(new.cust_name, '')) from '^([0-9]{6,})$'));
    if v_dk and exists (select 1 from public.dk_outbox where dk_ref = v_ref and body like '%17:00부터 배달(출발)%') then return null; end if;
    perform public.chat_bot_post2(new.id,
      E'[오늘 12/31 안내]\n오후 5시부터 배달 및 픽업 가능합니다.\n다이닝도 오후 5시부터 가능합니다.' || case when v_dk then E'\n[🤖 자동응답]' else '' end,
      E'[Today, Dec 31]\nDelivery and pickup are available from 5:00 PM.\nDine-in is also available from 5:00 PM.');
  exception when others then raise warning 'before5 notice failed: %', sqlerrm;   -- 안내가 실패해도 주문은 막지 않음
  end;
  return null;
end $f$;
revoke all on function public.orders_before5_notify() from public, anon, authenticated;
drop trigger if exists orders_before5_notify on public.orders;
create trigger orders_before5_notify after insert on public.orders for each row execute function public.orders_before5_notify();

-- 같은 내용을 두 번 보내지 않게, 조리시간 안내에 붙였던 "배달 출발은 17:00부터" 줄은 뺌
do $m$
declare src text; n text;
begin
  src := pg_get_functiondef('public.orders_cook_eta_notify()'::regprocedure);
  n := regexp_replace(src, $a$    if now\(\) >= timestamptz '2026-12-31 08:00\+08'.*?    end if;\n$a$, '');
  if n = src or n like '%17:00부터예요%' or n not like '%"조리를 시작" 안내는%' then raise exception 'cook_eta anchor'; end if;
  execute n;
end $m$;
