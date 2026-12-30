-- 배달K 링크 안내 말투 통일 (사장님 12/30): "인터넷 창에 주소 넣고 혜택보기 / 배달위치 보기"
-- 배달K가 라라무브·그랩 외 링크 클릭을 막아서 주소를 직접 넣어야 열림. 라라무브 링크 안내는 눌리므로 그대로 둠
do $m$
declare src text; n text;
begin
  src := pg_get_functiondef('public.orders_dk_done_benefit()'::regprocedure);
  n := replace(src, $a$주소는 복붙 해서 열어주세요$a$, $b$인터넷 창에 주소 넣고 혜택보기$b$);
  if n = src then raise exception 'benefit text not found'; end if;
  execute n;

  src := pg_get_functiondef('public.orders_rider_notify()'::regprocedure);
  n := replace(src, $a$출발하면 아래 링크에서 기사님 위치를 실시간으로 볼 수 있어요 👇\n' || u;$a$,
                    $b$👉 ' || u || E'\n출발하면 인터넷 창에 주소 넣고 배달위치 보기';$b$);
  if n = src then raise exception 'rider text not found'; end if;
  execute n;

  src := pg_get_functiondef('public.orders_status_notify()'::regprocedure);
  n := replace(src, $a$기사님 위치를 아래 링크에서 실시간으로 볼 수 있어요 👇' || E'\n' || u,$a$,
                    $b$👉 ' || u || E'\n인터넷 창에 주소 넣고 배달위치 보기',$b$);
  if n = src then raise exception 'status text not found'; end if;
  execute n;
end $m$;
