-- 배달K 완료 안내 문구 짧게 (사장님 12/30). 맨 앞 🔔 는 확장 프로그램·chat-ai 가 자동 안내로 구분하는 표시라 빼지 말 것
do $m$
declare src text; n text;
begin
  src := pg_get_functiondef('public.orders_dk_done_benefit()'::regprocedure);
  n := replace(src, $a$E'🔔 🎁 빨통 혜택보기\n👉 https://paltong-order.com\n인터넷 창에 주소 넣고 혜택보기'$a$, $b$E'🔔 인터넷 창에 주소 넣고 혜택보기\n👉 https://paltong-order.com'$b$);
  if n = src then raise exception 'benefit text not found'; end if;
  src := n;
  n := replace(src, $a$body like '🔔 🎁 빨통 혜택보기%'$a$, $b$body like '🔔 %혜택보기%'$b$);
  if n = src then raise exception 'dedupe not found'; end if;
  execute n;
end $m$;
