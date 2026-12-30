-- 🎁 배달K 주문이 완료되면 "빨통 혜택보기" 웹사이트 안내를 한 번 보냄 (사장님 12/30, 문구도 사장님 지정)
-- · 배달·픽업 모두 · 주문당 한 번 · 취소 주문 제외 · [🤖 자동응답]은 보낼 때 dk_outbox_take 가 붙임
create or replace function public.orders_dk_done_benefit() returns trigger
language plpgsql security definer set search_path to 'public' as $$
declare v_ref text;
begin
  if new.status <> 'done' or old.status in ('done', 'cancelled') then return new; end if;
  if new.source is distinct from 'external' or new.channel is distinct from 'DK' then return new; end if;
  begin
    if greatest(new.created_at, new.scheduled_at) < now() - interval '12 hours' then return new; end if;   -- 지난 주문을 뒤늦게 정리할 때는 안 보냄
    v_ref := coalesce((select dk_id from public.dk_order_sync where order_id = new.id limit 1),
                      substring(coalesce(new.memo, '') from 'DK 주문아이디 ([0-9]+)'),
                      substring(trim(coalesce(new.cust_name, '')) from '^([0-9]{6,})$'));
    if v_ref is null or exists (select 1 from public.dk_outbox where (order_id = new.id or dk_ref = v_ref) and body like '🔔 🎁 빨통 혜택보기%') then return new; end if;
    insert into public.dk_outbox(dk_ref, order_id, body) values (v_ref, new.id, E'🔔 🎁 빨통 혜택보기\n👉 https://paltong-order.com\n주소는 복붙 해서 열어주세요');   -- 마지막 줄은 dk_link_paste_wording.sql 에서 바뀜
  exception when others then raise warning 'dk done benefit failed: %', sqlerrm;   -- 안내가 실패해도 완료는 막지 않음
  end;
  return new;
end $$;
revoke all on function public.orders_dk_done_benefit() from public, anon, authenticated;
create or replace trigger orders_status_notify_benefit after update of status on public.orders for each row execute function public.orders_dk_done_benefit();
