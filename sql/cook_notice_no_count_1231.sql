-- 조리시간안내에 앞 주문 개수를 말하지 않고 "앞에 주문이 밀려 있어요"만 (사장님 12/31). 시간 기준(40분·50분·1시간 이상)은 그대로
do $m$
declare s text; n text;
begin
  s := pg_get_functiondef('public.orders_cook_eta_notify()'::regprocedure);
  n := replace(s, $a$현재 앞에 주문이 %s개 있어요.$a$, $a$현재 앞에 주문이 밀려 있어요.$a$);
  n := replace(n, $a$기다려 주셔서 감사합니다 🙏', n,$a$, $a$기다려 주셔서 감사합니다 🙏',$a$);
  n := replace(n, $a$There %s ahead of yours right now, so$a$, $a$We have orders ahead of yours right now, so$a$);
  n := replace(n, $a$case when n = 1 then 'is 1 order' else 'are ' || n || ' orders' end, $a$, '');
  if n = s or n like '%s개 있어요%' or n like '%is 1 order%' or n like '%🙏'', n,%' then raise exception 'eta anchor'; end if;
  execute n;
  s := pg_get_functiondef('public.dk_inbox_closing_notice()'::regprocedure);
  n := replace(s, $a$앞에 주문이 %s개 있어 조리에 1시간 이상 걸려서, %s 이후에 완성될 것 같아요.', n, $a$, $a$앞에 주문이 밀려 있어 조리에 1시간 이상 걸려서, %s 이후에 완성될 것 같아요.', $a$);
  n := replace(n, $a$앞에 주문이 %s개 있어 조리에 %s분 정도 걸려서, %s쯤 완성될 것 같아요.', n, $a$, $a$앞에 주문이 밀려 있어 조리에 %s분 정도 걸려서, %s쯤 완성될 것 같아요.', $a$);
  if n = s or n like '%개 있어 조리%' then raise exception 'closing anchor'; end if;
  execute n;
end $m$;
