-- 웹 채팅 자주 묻는 질문 "영업시간": 12/31 ~ 1/2 오전 8시에는 연말 영업시간 + 쿠폰으로 답함 (사장님 12/31). 그 뒤엔 저절로 원래 답
do $m$
declare src text; n text;
begin
  src := pg_get_functiondef('public.chat_faq(uuid,integer,text)'::regprocedure);
  n := replace(src, $a$  v_q := f->>'q';$a$, $b$  if now() < timestamptz '2027-01-02 08:00+08' and f->>'q' like '%영업시간%' then
    f := f || jsonb_build_object(
      'a', case when now() < timestamptz '2027-01-01 04:30+08' then E'📢 12/31 영업시간 안내\n• 주문 시작: 오후 3시 (오전 7:50까지는 평소대로 영업)\n• 배달·픽업 시작: 오후 5시\n• 라스트오더: 1/1 새벽 4시 30분 (마감 5시)\n• 1/1(금)은 휴무 · 1/2(토) 오전 8시부터 정상 영업\n\n🎟 12/31 쿠폰: BYE2026\n₱1,000 이상 주문 시 (배달비 제외)\n• 픽업: 15% 할인\n• 배달: 5% 할인 또는 계란찜 서비스\n최대 ₱500 할인, 다른 쿠폰과 중복 불가'
                else E'1/1(금)은 휴무예요. 1/2(토) 오전 8시부터 정상 영업합니다. 새해 복 많이 받으세요 🙏' end,
      'a_en', case when now() < timestamptz '2027-01-01 04:30+08' then E'📢 Dec 31 hours\n• Orders open: 3:00 PM (open as usual until 7:50 AM)\n• Delivery & pickup start: 5:00 PM\n• Last order: 4:30 AM, Jan 1 (closing 5:00 AM)\n• Closed Fri, Jan 1 · open again Sat, Jan 2, 8:00 AM\n\n🎟 Dec 31 coupon: BYE2026\nOrders ₱1,000+ (excl. delivery fee)\n• Pickup: 15% off\n• Delivery: 5% off or free Gyeran Jjim\nMax ₱500 off, can''t combine with other coupons'
                else E'Closed on Fri, Jan 1. We open again on Sat, Jan 2 at 8:00 AM. Happy New Year 🙏' end);
  end if;
  v_q := f->>'q';$b$);
  if n = src then raise exception 'chat_faq anchor not found'; end if;
  execute n;
end $m$;
