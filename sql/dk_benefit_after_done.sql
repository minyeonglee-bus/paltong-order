-- 혜택보기 문자는 배달K "배달이 완료 되었습니다" 다음에 나가게 (사장님 12/31)
do $m$
declare src text; n text;
begin
  -- 1) 배달K 완료 버튼은 혜택 문자를 기다리지 않음 (다른 안내는 지금처럼 먼저 나감)
  src := pg_get_functiondef('public.dk_status_report(text,jsonb)'::regprocedure);
  n := replace(src, $a$b.order_id = o.id and b.sent_at is null and b.created_at$a$, $b$b.order_id = o.id and b.sent_at is null and b.body not like '🔔 %혜택보기%' and b.created_at$b$);
  if n = src then raise exception 'status_report anchor not found'; end if;
  execute n;
  -- 2) 혜택 문자는 배달K가 완료(6)됐거나 카드가 사라진 뒤에 꺼냄. 15분 넘게 완료가 안 되면 그냥 보냄
  src := pg_get_functiondef('public.dk_outbox_take(text)'::regprocedure);
  n := replace(src, $a$       and (taken_at is null or taken_at < now() - interval '2 minutes')$a$, $b$       and (taken_at is null or taken_at < now() - interval '2 minutes')
       and not (body like '🔔 %혜택보기%' and created_at > now() - interval '15 minutes'
                and exists (select 1 from public.dk_order_sync s where s.dk_id = dk_outbox.dk_ref and not s.dk_gone and coalesce(s.dk_level, 0) < 6))$b$);
  if n = src then raise exception 'outbox_take anchor not found'; end if;
  execute n;
end $m$;
