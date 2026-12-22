-- 📥 체크박스 품목(양념·간장·마늘 소스) 입고일 (사장님 2026-12-22)
--  · 주문필요 체크를 풀 때 입고일을 적음 → 재고 화면 "마지막 입고". 수량·inv_moves 는 안 바꿈
alter table public.inv_items add column if not exists flag_in_on date, add column if not exists flag_in_by text;
