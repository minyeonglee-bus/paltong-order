-- 🧑‍🍳 직원(Staff) 배달 출발 안내 (사장님 12/26)
-- 직원 배달은 위치 링크가 없으므로, 출발할 때 "매장 직원이 직접 배달" 안내를 주문당 한 번 보냄 (배달K·웹 공통, 웹은 평소 출발 문구 대신)
-- [🤖 자동응답] 표시는 배달K로 보낼 때 dk_outbox 쪽에서 자동으로 붙음
do $mig$
declare d text; a text := E'    elsif new.source = ''external'' and new.channel = ''DK'' then\n      -- 배달K가 출발을';
  b text := E'    elsif new.staff_delivery and new.rider_id is null then   -- 직원 배달 출발 안내 (사장님 12/26)\n'
    || E'      v_ko := E''🛵 매장 직원이 직접 배달하러 출발했어요!\\n가까운 거리라 위치 링크는 따로 없어요. 곧 도착하니 받으실 준비 부탁드립니다 🙏'';\n'
    || E'      v_en := E''🛵 Our store staff has left to deliver your order in person!\\nIt is a short distance, so there is no tracking link. They will arrive soon, so please be ready 🙏'';\n';
begin
  d := pg_get_functiondef('public.orders_status_notify()'::regprocedure);
  if position('직원 배달 출발 안내' in d) > 0 then return; end if;
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'anchor mismatch'; end if;
  execute replace(d, a, b || a);
end $mig$;
