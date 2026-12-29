-- 사장님 2026-12-30: 00시 마감 취소 → 하루 = 08시~08시, 오전 7:50~8:00 주문 중지도 그대로 유지 (midnight_day.sql · no_closing_window.sql 을 끔)
create or replace function public.midnight_from() returns date language sql immutable as $$ select date '9999-12-30' $$;
