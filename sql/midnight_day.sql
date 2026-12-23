-- 🌙 영업일을 08시 → 00시 기준으로 (사장님 2026-12-23). 2027-01-02부터 00:00~24:00 = 하루, 주문번호도 00시에 1번부터.
-- 캐시북 midnight_close.sql (settings.midnight_from) · common.js MIDNIGHT_FROM 과 같은 날짜여야 함.
create or replace function public.midnight_from() returns date language sql immutable as $$ select date '2027-01-02' $$;
create or replace function public.biz_day(t timestamptz) returns date language sql stable as $$
  select case when (t at time zone 'Asia/Manila')::date >= public.midnight_from() then (t at time zone 'Asia/Manila')::date
              else ((t at time zone 'Asia/Manila') - interval '8 hours')::date end;
$$;
create or replace function pg_temp.patch(fn text, a text, b text) returns void language plpgsql as $p$
declare s text; o oid;
begin
  select oid into strict o from pg_proc where pronamespace = 'public'::regnamespace and proname = fn;
  s := pg_get_functiondef(o);
  if position(b in s) > 0 then return; end if;
  if (length(s) - length(replace(s, a, ''))) / length(a) <> 1 then raise exception 'patch %: expected exactly 1 match', fn; end if;
  execute replace(s, a, b);
end $p$;
select pg_temp.patch('cashbook_push', $$((now() at time zone 'Asia/Manila') - interval '8 hours')::date$$, $$public.biz_day(now())$$);
select pg_temp.patch('cashbook_menu_push', $$((now() at time zone 'Asia/Manila') - interval '8 hours')::date$$, $$public.biz_day(now())$$);
-- 받은 시각이 없는 완료 주문도, 00시를 넘겨 배달 완료됐으면 돈 받은 날(다음 날) 매출로 (admin.html cbPayDay 와 같음)
select pg_temp.patch('cashbook_row', $$coalesce(o.received_at, o.receipt_at)$$, $$coalesce(o.received_at, o.receipt_at, case when o.status = 'done' and o.order_date + 1 >= public.midnight_from() then o.delivered_at end)$$);
-- 매일 07:50 정리는 '방금 끝난 날'을 보내야 함: 00시 기준이면 어제, 예전 기준이면 그대로
select cron.schedule('paltong-cashbook-0750', '50 23 * * *', $$select public.cashbook_push(public.biz_day(now() - interval '8 hours'))$$);
