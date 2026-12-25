-- 🧑‍🍳 직원 배달 출발 안내 문구 수정 (사장님 12/26)
-- 외부 배송도 안 잡히고 기사도 없으면 먼 곳도 직원이 감 → "가까운 거리라 / 곧 도착" 표현 제거
-- staff_delivery_depart_msg.sql 다음에 실행
do $mig$
declare d text; n text;
begin
  d := pg_get_functiondef('public.orders_status_notify()'::regprocedure);
  if position('직원 배달이라 위치 링크는' in d) > 0 then return; end if;
  n := replace(d, '가까운 거리라 위치 링크는 따로 없어요. 곧 도착하니 받으실 준비 부탁드립니다 🙏', '직원 배달이라 위치 링크는 따로 없어요. 조심히 가져다드릴게요. 조금만 기다려 주세요 🙏');
  if n = d then raise exception 'ko not found'; end if;
  d := n;
  n := replace(d, 'It is a short distance, so there is no tracking link. They will arrive soon, so please be ready 🙏', 'There is no tracking link for staff deliveries. Thank you for waiting a little longer 🙏');
  if n = d then raise exception 'en not found'; end if;
  execute n;
end $mig$;
