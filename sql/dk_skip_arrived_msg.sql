-- 배달K 주문은 우리 "배달이 도착했습니다" 안내를 안 보냄 — 배달K가 "배달이 완료 되었습니다"를 직접 보내서 중복 (사장님 2026-12-22)
--  · 웹 주문(우리 채팅)은 그대로 보냄
do $$
declare src text := pg_get_functiondef('public.orders_status_notify()'::regprocedure); n text;
begin
  if position('도착 안내 생략' in src) > 0 then return; end if;
  n := replace(src, 'elsif new.status = ''done'' and coalesce(new.order_type, ''delivery'') <> ''pickup'' then',
    'elsif new.status = ''done'' and coalesce(new.order_type, ''delivery'') <> ''pickup'' then
    if new.source = ''external'' and new.channel = ''DK'' then return new; end if;   -- 배달K가 완료를 직접 알려줌 → 도착 안내 생략 (사장님 12/22)');
  if n = src then raise exception 'pattern not found'; end if;
  execute n;
end $$;
