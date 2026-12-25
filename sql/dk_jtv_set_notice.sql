-- 🎤 배달K 주문이 저장된 JTV 매장(jtv_places)으로 오면 "주문웹에서 JTV용 세트메뉴 확인 가능" 안내 (사장님 12/26, DK-19부터)
-- · 주문 확인(confirmed) 때 주문당 한 번 · JTV 판정은 주문웹과 같은 위치 기준 · [🤖 자동응답]은 보낼 때 자동으로 붙음
-- · 문구에 '복사'를 쓰지 말 것: chat-ai linkhelp 가 직원이 이미 복사 안내를 한 것으로 봐서 기사 위치 링크 도움말이 안 나감
create or replace function public.is_jtv_at(p_lat double precision, p_lng double precision) returns boolean
language sql stable set search_path to 'public' as $$
  select exists (select 1 from public.jtv_places p where p.active and p_lat is not null and p_lng is not null
    and 6371000 * 2 * asin(sqrt(power(sin(radians(p_lat - p.lat)/2),2) + cos(radians(p.lat))*cos(radians(p_lat))*power(sin(radians(p_lng - p.lng)/2),2))) <= p.radius_m)
$$;

create or replace function public.orders_jtv_set_notify() returns trigger
language plpgsql security definer set search_path to 'public' as $$
begin
  if new.status <> 'confirmed' or new.source is distinct from 'external' or new.channel is distinct from 'DK' then return new; end if;
  if tg_op = 'UPDATE' and coalesce(old.status, '') not in ('new', 'accepted', 'awaiting_payment', 'receipt_submitted') then return new; end if;
  if coalesce(new.order_type, 'delivery') = 'pickup' then return new; end if;
  begin
    if public.is_jtv_at(new.lat, new.lng) then
      perform public.chat_bot_post2(new.id,
        E'🎤 주문웹에서는 JTV용 세트메뉴를 확인하실 수 있어요!\n인터넷 주소창에 paltong-order.com 을 입력하고 JTV 매장을 선택하시면 맨 위에 보여요. 다음 주문 때 이용해 보세요 😊',
        E'🎤 You can see our JTV set menus on our order website!\nGo to paltong-order.com and choose your JTV venue. The sets are at the top. Try it for your next order 😊');
    end if;
  exception when others then raise warning 'jtv set notify failed: %', sqlerrm;   -- 안내가 실패해도 주문 확인은 막지 않음
  end;
  return new;
end $$;

-- 이름순으로 실행되므로 예상 시간 안내(orders_wait_notify) 다음에 나감
drop trigger if exists orders_wait_notify_jtv on public.orders;
create trigger orders_wait_notify_jtv after insert or update of status on public.orders for each row execute function public.orders_jtv_set_notify();
