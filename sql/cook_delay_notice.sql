-- 조리 지연 안내 (사장님 12/29): 조리 시작 후 35분이 지나도 '조리완료'가 안 눌리면 손님에게 사과 + 조리중 안내를 주문당 한 번 자동으로 보냄
-- 배달K → dk_outbox, 웹 → 주문 채팅 (chat_bot_post2 가 같은 제목은 한 번만 보냄). 매장 테이블·예약 주문은 제외
create or replace function public.cook_delay_notice_run()
 returns void language plpgsql security definer set search_path to 'public'
as $function$
declare r record;
begin
  for r in
    select o.id from public.orders o
     where o.status = 'confirmed' and o.cooked_at is null and o.picked_up_at is null and o.scheduled_at is null
       and coalesce(o.order_prefix, '') <> 'T' and coalesce(o.source, '') <> 'dine'
       and (coalesce(o.source, '') <> 'external' or o.channel = 'DK')
       and coalesce(o.confirmed_at, o.created_at) <= now() - interval '35 minutes'
       and coalesce(o.confirmed_at, o.created_at) >  now() - interval '2 hours'   -- 오래 방치된 주문에는 뒤늦게 보내지 않음
     order by o.created_at
  loop
    begin
      perform public.chat_bot_post2(r.id,
        '[조리지연안내]' || E'\n' || '기다리게 해드려 죄송합니다 🙏 아직 몇 가지 음식이 조리 중이에요. 조금만 더 기다려 주시면 감사하겠습니다.',
        '[Cooking delay]' || E'\n' || 'We are sorry to keep you waiting 🙏 A few of your dishes are still being cooked. Thank you for waiting just a little longer.');
    exception when others then raise warning 'cook delay notice failed %: %', r.id, sqlerrm;
    end;
  end loop;
end $function$;
revoke all on function public.cook_delay_notice_run() from public, anon, authenticated;
select cron.schedule('paltong-cook-delay-notice', '* * * * *', 'select public.cook_delay_notice_run()');
