-- 배달K: 기사 위치 링크 위에 "배달위치확인"이라고 적음 (사장님 2026-12-24)
--  · 기사 배정 문자 + 출발할 때 따로 보내는 링크 문자 · 여러 번 실행해도 한 번만 들어감
do $$
declare src text; n text;
begin
  src := pg_get_functiondef('public.orders_rider_notify()'::regprocedure);
  if position('배달위치확인' in src) = 0 then
    n := replace(src, '\n📍 출발하면 아래 링크에서', '\n📍 배달위치확인\n출발하면 아래 링크에서');
    if n = src then raise exception 'rider_notify: pattern not found'; end if;
    execute n;
  end if;
  src := pg_get_functiondef('public.orders_status_notify()'::regprocedure);
  if position('배달위치확인' in src) = 0 then
    n := replace(src, '''📍 기사님 위치를 아래 링크에서', 'E''📍 배달위치확인\n기사님 위치를 아래 링크에서');
    if n = src then raise exception 'status_notify: pattern not found'; end if;
    execute n;
  end if;
end $$;
