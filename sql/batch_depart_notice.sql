-- 🛵 같은 기사가 여러 건을 가지고 출발하면 "근처 배달과 함께 출발했어요" 안내 (사장님 12/31)
-- - 출발(배달 중)로 바뀐 주문 + 같은 기사가 아직 배달 중인 다른 주문(15분 안에 출발한 것) 손님에게 주문당 한 번
-- - 먼저 출발로 누른 주문은 두 번째 주문이 출발하는 순간 같이 안내 · 직원 배달·라라무브·픽업·이미 도착한 주문은 제외
-- - 한 건만 가면 안 나감 (배달K가 출발을 직접 알려줌)
create or replace function public.orders_together_notify() returns trigger
language plpgsql security definer set search_path = public as $$
declare x record; n int;
begin
  if new.status <> 'delivering' or old.status is not distinct from 'delivering' or new.rider_id is null or coalesce(new.order_type, 'delivery') = 'pickup' then return new; end if;
  begin
    select count(*) into n from public.orders
     where rider_id = new.rider_id and id <> new.id and status = 'delivering' and arrived_at is null
       and coalesce(order_type, 'delivery') <> 'pickup' and picked_up_at > now() - interval '2 hours';
    if n = 0 then return new; end if;
    for x in select id from public.orders
      where rider_id = new.rider_id and status = 'delivering' and arrived_at is null and coalesce(order_type, 'delivery') <> 'pickup'
        and (id = new.id or picked_up_at > now() - interval '15 minutes') order by created_at, id
    loop
      perform public.chat_bot_post2(x.id,
        E'🛵 근처 배달과 함께 출발했어요!\n기사님이 고객님 음식과 근처 주문을 같이 가지고 출발해서 순서대로 배달하고 있어요. 지도에 다른 곳으로 가는 것처럼 보일 수 있으니 조금만 기다려 주세요. 감사합니다 🙏',
        E'🛵 Your order left together with other nearby deliveries!\nThe rider is carrying your food and nearby orders, and is delivering them one by one. The map may show the rider going somewhere else first. Thank you for waiting 🙏');
    end loop;
  exception when others then raise warning 'together notify failed: %', sqlerrm;   -- 안내가 실패해도 출발은 막지 않음
  end;
  return new;
end $$;
revoke execute on function public.orders_together_notify() from public, anon, authenticated;
create or replace trigger orders_together_notify after update of status on public.orders
  for each row execute function public.orders_together_notify();
