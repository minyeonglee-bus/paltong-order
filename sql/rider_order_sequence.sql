-- 🔢 기사에게 "가까운 순 말고 주문순으로 배달" 알림 (사장님 12/31)
-- 같은 기사가 2건 이상 가지고 있으면 주문 카드 메모 맨 위에 순서 표시 (설치형 앱·웹 기사 화면 둘 다 rider_orders 를 씀)
-- 묶음 배송 '첫 번째 집'(안내 생략)도 가까운 집 → 먼저 주문한 집
create or replace function public.rider_seq_note(p_order uuid) returns text[]
language sql stable security definer set search_path = public as $$
  with me as (select * from public.orders where id = p_order and status in ('confirmed', 'delivering') and rider_id is not null and coalesce(order_type, 'delivery') <> 'pickup'),
  g as (select o.id, o.order_prefix || '-' || o.order_no code, row_number() over (order by o.created_at, o.id) n, count(*) over () c,
               lag(o.order_prefix || '-' || o.order_no) over (order by o.created_at, o.id) prev
          from public.orders o, me where o.rider_id = me.rider_id and o.status = me.status and coalesce(o.order_type, 'delivery') <> 'pickup')
  select case when c < 2 then null when n = 1 then array[
      '⚠️ 주문순 배달 1/' || c || ' — 여기 먼저 가세요 (가까운 순 X)', '⚠️ DELIVER BY ORDER TIME: 1 of ' || c || ' — GO HERE FIRST (not the nearest)']
    else array[
      '⚠️ 주문순 배달 ' || n || '/' || c || ' — ' || prev || ' 먼저 배달하세요 (가까운 순 X)', '⚠️ DELIVER BY ORDER TIME: ' || n || ' of ' || c || ' — deliver ' || prev || ' first (not the nearest)'] end
    from g where id = p_order
$$;
revoke execute on function public.rider_seq_note(uuid) from public, anon, authenticated;

do $m$
declare d text; n text;
begin
  d := pg_get_functiondef('public.rider_orders()'::regprocedure);
  if position('rider_seq_note' in d) = 0 then
    n := replace(d, $a$'memo', o.memo, 'memo_en', o.memo_en,$a$, $b$'memo', nullif(concat_ws(' · ', (public.rider_seq_note(o.id))[1], nullif(o.memo, '')), ''),
          'memo_en', case when public.rider_seq_note(o.id) is null then o.memo_en else concat_ws(' · ', (public.rider_seq_note(o.id))[2], coalesce(nullif(o.memo_en, ''), nullif(o.memo, ''))) end,$b$);
    if n = d then raise exception 'rider_orders edit failed'; end if;
    execute n;
  end if;
  d := pg_get_functiondef('public.orders_together_notify()'::regprocedure);
  if position('dist_m' in d) > 0 then
    n := regexp_replace(d, '    -- 첫 번째로 받을 집.*?limit 1;', $b$    -- 첫 번째로 받을 집(먼저 주문한 집, 주문순 배달)은 빼고 보냄 (사장님 12/31)
    select id into v_first from public.orders
     where rider_id = new.rider_id and status = 'delivering' and arrived_at is null and coalesce(order_type, 'delivery') <> 'pickup'
     order by created_at, id limit 1;$b$);
    if n = d or position('dist_m' in n) > 0 then raise exception 'together edit failed'; end if;
    execute n;
  end if;
end $m$;
