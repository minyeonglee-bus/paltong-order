-- 🛵 묶음 배송 안내 (사장님 12/25)
-- ① 앞 주문 완료 → 같은 기사의 다음 주문(남은 것 중 먼저 들어온 것) 손님에게 "배달이 시작됐어요" (주문당 한 번)
-- ② '곧 도착합니다'는 지금 가는 한 집에만 (전에는 500m 안 주문 전부에 동시에 나갔음)
create or replace function public.orders_next_stop_notify() returns trigger
language plpgsql security definer set search_path = public as $$
declare nx public.orders; l public.rider_locations; r int;
begin
  if new.status <> 'done' or old.status is distinct from 'delivering' or new.rider_id is null then return new; end if;
  begin
    -- 이 주문에 아직 안 나간 '시작' 안내가 있으면 취소 (기사가 여러 건을 한꺼번에 완료로 누른 경우)
    delete from public.dk_outbox where order_id = new.id and sent_at is null and taken_at is null and body like '🔔 🛵 고객님 배달이 시작됐어요!%';
    select * into nx from public.orders
     where rider_id = new.rider_id and status = 'delivering' and id <> new.id and coalesce(order_type, 'delivery') <> 'pickup'
     order by created_at, id limit 1;
    if nx.id is null or nx.arrived_at is not null then return new; end if;
    perform public.chat_bot_post2(nx.id,
      E'🛵 고객님 배달이 시작됐어요!\n앞 주문 배달을 마치고 기사님이 지금 고객님께 가고 있어요. 곧 도착하니 받으실 준비 부탁드립니다. 오래 기다려 주셔서 감사합니다 🙏',
      E'🛵 Your delivery is on its way now!\nThe rider has finished the previous delivery and is heading to you. Please get ready to receive your order. Thank you for waiting 🙏');
    -- 이미 근처면 '곧 도착' 안내는 같은 말이라 생략
    select * into l from public.rider_locations where user_id = new.rider_id;
    select greatest(50, coalesce(near_radius_m, 500)) into r from public.shop_settings where id = 1;
    if nx.near_notified_at is null and nx.lat is not null and nx.lng is not null and l.updated_at > now() - interval '5 minutes'
       and public.dist_m(l.lat, l.lng, nx.lat, nx.lng) < r then
      update public.orders set near_notified_at = now() where id = nx.id;
    end if;
  exception when others then raise warning 'next stop notify failed: %', sqlerrm;   -- 안내가 실패해도 배달 완료는 막지 않음
  end;
  return new;
end $$;
revoke execute on function public.orders_next_stop_notify() from public, anon, authenticated;
drop trigger if exists orders_next_stop_notify on public.orders;
create trigger orders_next_stop_notify after update of status on public.orders
  for each row execute function public.orders_next_stop_notify();

do $m$
declare d text := pg_get_functiondef('public.rider_ping_as(uuid,double precision,double precision,real,real,real,real)'::regprocedure);
  a text := $x$status = 'delivering' and near_notified_at is null$x$;
begin
  if position('묶음 배송은 지금 가는 한 집만' in d) > 0 then return; end if;   -- 이미 적용됨
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'no single match'; end if;
  execute replace(d, a, a || $x$
                and not exists (select 1 from public.orders p where p.rider_id = v_uid and p.status = 'delivering'
                                  and (p.created_at, p.id) < (orders.created_at, orders.id))   -- 묶음 배송은 지금 가는 한 집만$x$);
end $m$;
