-- 🕗 마감 시간(7:50~8:00)에 들어온 배달K 배달 주문에 조리시간 안내를 바로 자동으로 보냄 (사장님 12/29 "늘 이 시간대 주문은 같은 대처로")
-- - 이 시간엔 우리 앱에 주문을 등록할 수 없어 안내가 늦어지므로, 배달K 주문이 접수함(dk_inbox)에 들어오는 순간 보냄
-- - 시간은 주문 들어온 시각 기준 (앞 주문 0개 = 치킨 35분(다른 음식도 있으면 35분 이상), 그 외 20~30분, 1개 = 40분, 2개 = 50분, 3개 이상 = 1시간 이상) · 더 걸릴 수 있다고 꼭 알림 (사장님 12/29) · [🤖 자동응답] 표시됨
-- - 8시 뒤 등록할 때 [조리시간안내] 가 또 나가지 않음 (bot_notice_once.sql 의 chat_bot_post2 가 dk_ref 로도 확인)
-- - in_closing_window 를 따르므로 마감 시간이 없어지는 2027-01-02 부터는 저절로 멈춤
create or replace function public.dk_inbox_closing_notice() returns trigger
language plpgsql security definer set search_path = public as $$
declare n int; v_items jsonb; v_when text; l timestamp := new.created_at at time zone 'Asia/Manila';
begin
  if new.dk_id is null or new.order_id is not null or coalesce(new.title, '') !~ '^배달' or not public.in_closing_window(new.created_at) then return null; end if;
  if exists (select 1 from public.dk_outbox where dk_ref = new.dk_id and body like '🔔 [조리시간안내]%') then return null; end if;
  -- 앞 주문: 조리 중인 주문 + 마감 시간이라 아직 등록 못 한 다른 배달K 주문
  n := public.cooking_ahead(null) + (select count(*) from public.dk_inbox i
        where i.id <> new.id and i.status = 'new' and i.dk_id is not null and i.created_at < new.created_at and i.created_at > new.created_at - interval '1 hour');
  -- 메뉴 줄("영계 통구이 770 ₱ x 1") → 메뉴 이름
  select jsonb_agg(jsonb_build_object('name', trim(regexp_replace(t, '\s+[\d,.]+\s*₱.*$', '')))) into v_items
    from regexp_split_to_table(coalesce(new.body, ''), E'\n') t where t ~ '₱\s*x\s*\d+';
  if n = 0 and public.has_chicken(v_items) and public.has_other_food(v_items) then   -- 🍗 치킨 + 다른 음식 = 35분 이상 (사장님 12/29)
    v_when := format('조리에 35분 이상 걸려서, %s 이후에 완성될 것 같아요.', to_char(l + interval '35 minutes', 'FMHH24"시" MI"분"'));
  elsif n = 0 and public.has_chicken(v_items) then
    v_when := format('조리에 35분 정도 걸려서, %s쯤 완성될 것 같아요.', to_char(l + interval '35 minutes', 'FMHH24"시" MI"분"'));
  elsif n = 0 then
    v_when := format('조리에 20~30분 정도 걸려서, %s~%s쯤 완성될 것 같아요.', to_char(l + interval '20 minutes', 'FMHH24"시" MI"분"'), to_char(l + interval '30 minutes', 'FMHH24"시" MI"분"'));
  elsif n >= 3 then
    v_when := format('앞에 주문이 %s개 있어 조리에 1시간 이상 걸려서, %s 이후에 완성될 것 같아요.', n, to_char(l + interval '1 hour', 'FMHH24"시" MI"분"'));
  else
    v_when := format('앞에 주문이 %s개 있어 조리에 %s분 정도 걸려서, %s쯤 완성될 것 같아요.', n, 30 + 10 * n, to_char(l + make_interval(mins => 30 + 10 * n), 'FMHH24"시" MI"분"'));
  end if;
  insert into public.dk_outbox (dk_ref, body) values (new.dk_id,
    '🔔 [조리시간안내]' || E'\n안녕하세요, 빨통입니다. 마감 시간(7:50~8:00)이라 접수 안내가 늦어질 수 있어요. 죄송합니다 🙏\n'
    || '조리는 주문이 들어오면 바로 시작해요. 주문하신 ' || to_char(l, 'FMHH24"시" MI"분"') || ' 기준으로 ' || v_when
    || ' 예상 시간이라 더 걸릴 수 있어요. 배달 시간은 별도이며, 거리와 교통 상황에 따라 달라요. 기다려 주셔서 감사합니다 🙏');
  return null;
exception when others then raise warning 'closing notice failed: %', sqlerrm; return null;   -- 안내가 실패해도 주문 접수는 막지 않음
end $$;
revoke execute on function public.dk_inbox_closing_notice() from public, anon, authenticated;
drop trigger if exists dk_inbox_closing_notice on public.dk_inbox;
create trigger dk_inbox_closing_notice after insert on public.dk_inbox
  for each row execute function public.dk_inbox_closing_notice();
