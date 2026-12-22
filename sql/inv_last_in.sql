-- =====================================================================
-- 📥 품목별 마지막 입고 날짜 (사장님 2026-12-22)
--  · 읽기 전용 뷰. 재고 숫자·기록은 안 바꿈. security_invoker → inv_moves RLS(관리자만) 그대로
--  · 진짜 입고가 아닌 기록은 뺌:
--    1) 전체 리셋 뒤 24시간 안, 첫 실사 전에 넣은 "입고" (12/20 15:24 처럼 전체 재고를 입고 칸에 넣은 것)
--    2) 12/4~12/6 에 한 번에 5개 품목 이상 넣은 "입고" (전체 재고를 입고로 넣고 버림으로 되돌린 것)
-- =====================================================================
create or replace view public.inv_last_in with (security_invoker = true) as
with fc as (
  select c.item_id, min(c.id) as id
  from inv_moves c join inv_settings s on s.id = 1
  where c.kind = 'count' and c.created_at >= s.recount_at
  group by c.item_id
), ins as (
  select m.id, m.item_id, m.by_name, m.created_at,
         count(*) over (partition by date_trunc('minute', m.created_at), m.by_name) as batch
  from inv_moves m where m.kind = 'in' and m.delta > 0
)
select distinct on (i.item_id) i.item_id, i.created_at as last_in, i.by_name
from ins i
left join inv_settings s on s.id = 1
left join fc on fc.item_id = i.item_id
where not coalesce(i.created_at >= s.recount_at and i.created_at < s.recount_at + interval '24 hours' and i.id < fc.id, false)
  and not (i.batch >= 5 and i.created_at >= '2026-12-04 00:00+08' and i.created_at < '2026-12-07 00:00+08')
order by i.item_id, i.created_at desc, i.id desc;

revoke all on public.inv_last_in from anon, authenticated;
grant select on public.inv_last_in to authenticated;
