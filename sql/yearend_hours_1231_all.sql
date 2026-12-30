-- 12/31·1/1 영업시간을 모든 안내·자동응답에 똑같이 (사장님 12/31 02:33). 1/2 오전 8시 이후엔 저절로 원래대로
-- 12/31 00:00~07:50 정상 · 08:00~14:50 휴식 · 15:00 주문 · 17:00 홀·배달(출발)·포장 픽업 / 1/1 00:00~05:00 (마지막 주문 04:30), 이후 휴무
do $m$
declare src text; n text; i int; j int; v_notes text; v_dk text; sec text; k int;
begin
  -- 1) 웹 채팅 FAQ "영업시간"
  src := pg_get_functiondef('public.chat_faq(uuid,integer,text)'::regprocedure);
  i := position($a$      'a', case when now() < timestamptz '2027-01-01 04:30+08'$a$ in src);
  j := position($a$  end if;$a$ in substr(src, i));
  if i = 0 or j = 0 then raise exception 'chat_faq anchor'; end if;
  n := left(src, i - 1) || $b$      'a', case when now() < timestamptz '2027-01-01 04:30+08' then E'📢 연말연시 영업시간 안내\n\n12/31(목)\n• 00:00~07:50 정상영업\n• 08:00~14:50 휴식\n• 15:00부터 주문 가능\n• 17:00부터 홀 · 배달(출발) · 포장 픽업 가능\n\n1/1(금)\n• 00:00~05:00 영업 (마지막 주문 04:30)\n• 이후 휴무\n• 1/2(토) 08:00부터 정상영업\n\n🎟 12/31 쿠폰: BYE2026\n₱1,000 이상 주문 시 (배달비 제외)\n• 픽업: 15% 할인\n• 배달: 5% 할인 또는 계란찜 서비스\n최대 ₱500 할인, 다른 쿠폰과 중복 불가'
                else E'1/1(금) 마지막 주문(04:30)이 마감됐고, 05:00 이후는 휴무예요. 1/2(토) 08:00부터 정상영업합니다. 새해 복 많이 받으세요 🙏' end,
      'a_en', case when now() < timestamptz '2027-01-01 04:30+08' then E'📢 Year-end hours\n\nThu, Dec 31\n• 12:00 AM–7:50 AM: open as usual\n• 8:00 AM–2:50 PM: break (closed)\n• Orders open from 3:00 PM\n• Dine-in, delivery (departure) & pickup from 5:00 PM\n\nFri, Jan 1\n• 12:00 AM–5:00 AM: open (last order 4:30 AM)\n• Closed after that\n• Open again Sat, Jan 2, 8:00 AM\n\n🎟 Dec 31 coupon: BYE2026\nOrders ₱1,000+ (excl. delivery fee)\n• Pickup: 15% off\n• Delivery: 5% off or free Gyeran Jjim\nMax ₱500 off, can''t combine with other coupons'
                else E'Last order for Jan 1 (4:30 AM) has closed, and we are closed from 5:00 AM. We open again on Sat, Jan 2 at 8:00 AM. Happy New Year 🙏' end);
$b$ || substr(src, i + j - 1);
  execute n;

  -- 2) 배달K 7:50~8:00 자동 안내: 12/31 에는 "바로 조리" 대신 영업시간, 1/1 에는 휴무 안내
  src := pg_get_functiondef('public.dk_inbox_closing_notice()'::regprocedure);
  n := replace(src, $a$  -- 앞 주문: 조리 중인$a$, $b$  if l::date in (date '2026-12-31', date '2027-01-01') then
    insert into public.dk_outbox (dk_ref, body) values (new.dk_id, '🔔 [조리시간안내]' || E'\n안녕하세요, 빨통입니다. ' ||
      case when l::date = date '2026-12-31'
        then E'오늘(12/31)은 07:50까지 영업하고 08:00~14:50은 휴식 시간이에요. 15:00부터 주문, 17:00부터 배달(출발)·포장 픽업이 가능합니다.'
        else E'1/1(금)은 마지막 주문이 04:30에 마감되어 휴무예요. 1/2(토) 08:00부터 정상영업합니다.' end
      || E'\n주문하신 내용은 직원이 확인하고 다시 안내드릴게요. 죄송합니다 🙏');
    return null;
  end if;
  -- 앞 주문: 조리 중인$b$);
  if n = src then raise exception 'closing_notice anchor'; end if;
  execute n;

  -- 3) 조리시간 자동 안내: 12/31 08:00~17:00 에는 배달 출발이 17:00부터라고 함께 안내
  src := pg_get_functiondef('public.orders_cook_eta_notify()'::regprocedure);
  n := replace(src, $a$    -- "조리를 시작" 안내는$a$, $b$    if now() >= timestamptz '2026-12-31 08:00+08' and now() < timestamptz '2026-12-31 17:00+08' then
      v_ko := v_ko || E'\n📢 오늘(12/31) 배달 출발은 17:00부터예요.';
      v_en := v_en || E'\n📢 Today (Dec 31), deliveries leave from 5:00 PM.';
    end if;
    -- "조리를 시작" 안내는$b$);
  if n = src then raise exception 'cook_eta anchor'; end if;
  execute n;

  -- 4) 1/1 04:30 (마지막 주문) ~ 1/2 08:00: 손님 웹 주문·메뉴 추가 막기 (직원이 넣는 외부·매장 주문은 허용)
  src := pg_get_functiondef('public.orders_store_open_guard()'::regprocedure);
  n := replace(src, $a$  select coalesce(store_open, true) into v_open$a$, $b$  if now() >= timestamptz '2027-01-01 04:30+08' and now() < timestamptz '2027-01-02 08:00+08' then
    if tg_op = 'INSERT' then
      if coalesce(new.source, 'web') not in ('external', 'dine') then raise exception 'store_closed'; end if;
    elsif new.items_added_at is distinct from old.items_added_at then raise exception 'store_closed'; end if;
  end if;
  select coalesce(store_open, true) into v_open$b$);
  if n = src then raise exception 'open_guard anchor'; end if;
  execute n;
  src := pg_get_functiondef('public.orders_bye2026_guard()'::regprocedure);
  n := replace(src, $a$  end if;
  return new;$a$, $b$    if new.scheduled_at > timestamptz '2027-01-01 05:00+08' and new.scheduled_at < timestamptz '2027-01-02 08:00+08' then raise exception 'ye_sched_closed'; end if;
  end if;
  return new;$b$);
  if n = src then raise exception 'bye_guard anchor'; end if;
  execute n;

  -- 5) AI 답변 메모: 웹 메모는 배달K AI 도 같이 읽으므로 한 곳(ai_chat_notes)에만 두고, 배달K 쪽 예전 문구는 뺌
  sec := $s$YEAR-END HOURS (owner 2026-12-31; overrides every "open 24 hours", "OPEN now" and "7:50-8:00 AM pause" statement in the store info, FAQ and other notes, until January 2, 2027 8:00 AM Manila). Compare with the current Manila time and answer for the time the customer means:
- Dec 31 (Thu) 00:00-07:50: open as usual.
- Dec 31 08:00-14:50: break, closed. No orders accepted from 07:50 until 15:00.
- Dec 31 15:00: orders open.
- Dec 31 17:00: dine-in (홀), delivery DEPARTURE (배달 출발) and takeout pickup (포장 픽업) start. Orders placed 15:00-17:00 leave or are picked up from 17:00; when such a customer asks how long it takes, also tell them this.
- Jan 1 (Fri) 00:00-05:00: open. Last order (마지막 주문) 04:30. No orders after 04:30.
- Jan 1 after 05:00: closed (휴무) all day.
- Jan 2 (Sat) 08:00: open again, then as usual.
When asked about opening hours, ordering, dine-in, delivery or pickup for today, tonight, tomorrow, New Year's Eve or New Year's Day, give these hours directly (no handoff). Korean wording: "12/31(목) 00:00~07:50 정상영업, 08:00~14:50 휴식, 15:00부터 주문 가능, 17:00부터 홀·배달(출발)·포장 픽업 가능 / 1/1(금) 00:00~05:00 영업, 마지막 주문 04:30, 이후 휴무". Never say the store is open 24 hours for Dec 31 or Jan 1. After January 2, 2027 8:00 AM ignore this section.$s$;
  select ai_chat_notes, ai_dk_notes into v_notes, v_dk from public.shop_settings where id = 1;
  k := position('YEAR-END HOURS (owner 2026-12-31' in v_dk);
  if k = 0 or v_notes like '%YEAR-END HOURS%' or substr(v_dk, k) !~ 'ignore this section\.\s*$' then raise exception 'notes anchor'; end if;
  update public.shop_settings set ai_dk_notes = rtrim(left(v_dk, k - 1), E' \n'), ai_chat_notes = v_notes || E'\n\n' || sec where id = 1;

end $m$;
