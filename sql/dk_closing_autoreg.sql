-- 🕗 마감 시간(7:50~8:00) 배달K 주문은 관리자 화면이 8시에 자동 등록 (admin.html dkHold) → 8시 정각 누락 점검에서 잠깐 제외 (사장님 12/29)
-- dk_missing_check 의 반복문 조건에 아래 한 줄만 추가
do $$
declare d text; n text; a text := 'where not exists (select 1 from public.dk_order_sync s where s.dk_id = c.dk and s.dk_gone)';
begin
  select pg_get_functiondef('public.dk_missing_check()'::regprocedure) into d;
  if d ~ 'in_closing_window' then return; end if;
  n := replace(d, a, a || E'\n      and not exists (select 1 from public.dk_inbox w where w.dk_id = c.dk and public.in_closing_window(w.created_at) and w.created_at > now() - interval ''15 minutes'')');
  if n = d then raise exception 'pattern not found'; end if;
  execute n;
end $$;
