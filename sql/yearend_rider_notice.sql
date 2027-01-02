-- 🎄 "외부 기사님 예약이 어렵다" 안내: 매년 11/1 00:00 ~ 1/1 24:00 (마닐라)에만 (사장님 2027-01-02). 그 외 기간에는 안 나감
create or replace function public.yearend_rider_season(p_at timestamptz default now()) returns boolean
language sql stable set search_path = public as $$
  select to_char(p_at at time zone 'Asia/Manila', 'MMDD') >= '1101' or to_char(p_at at time zone 'Asia/Manila', 'MMDD') = '0101'
$$;
revoke execute on function public.yearend_rider_season(timestamptz) from public, anon, authenticated;

-- 조리완료 안내 (기사 미정일 때만 시즌 문구)
create or replace function public.cook_done_msg(o public.orders, p_at timestamptz default now()) returns text[]
language sql stable set search_path = public as $$
  select case
    when o.rider_id is not null then
      array[E'🍳 조리가 끝났어요!\n🛵 기사님이 배정됐어요! 곧 출발합니다.', E'🍳 Your food is ready!\n🛵 A rider has been assigned! Leaving soon.']
    when coalesce(o.staff_delivery, false) then
      array['🍳 조리가 끝났어요! 매장 직원이 곧 출발합니다.', '🍳 Your food is ready! Our store staff will leave soon.']
    when public.order_courier_name(o) is null and public.yearend_rider_season(p_at) then
      array[E'🍳 조리가 끝났어요! 지금 기사님을 배정하고 있어요 🛵\n연말연시 기간이라 외부 기사님 예약이 평소보다 어려워 배정에 시간이 걸릴 수 있어요. 기사님이 배정되면 바로 알려드릴게요. 기다려 주셔서 감사합니다 🙏',
            E'🍳 Your food is ready! We are assigning a rider now 🛵\nOutside riders are harder to book during the holiday season, so this may take a little longer. We will let you know as soon as a rider is assigned. Thank you for waiting 🙏']
    else array['🍳 조리가 끝났어요! 기사님이 배정되면 바로 출발합니다.', '🍳 Your food is ready! It goes out as soon as a rider is assigned.'] end
$$;

-- [배송안내] 질문: "라라무브는 예약이 어려워…" 문장은 시즌에만. ("함께 가져다드리려고 하는데 괜찮으실까요"는 chat-ai/togetherhelp.ts 가 찾으므로 그대로)
create or replace function public.together_ask_msg_at(p_at timestamptz) returns text[]
language sql stable set search_path = public as $$
  select array[
    E'[배송안내]\n' || case when s then '라라무브(외부 배송)는 기사님 예약이 어려워 더 늦어질 수 있어요. 그래서 ' else '' end
      || E'저희 직원이 근처 배달과 함께 가져다드리려고 하는데 괜찮으실까요? 가는 길에 다른 배달을 먼저 들를 수 있어요.\n\n🛵 근처 배송이 괜찮으시면 → "네"\n🚚 라라무브를 원하시면 → "라라무브"\n\n라고 답해 주세요. 3분 이내로 답변이 없으시면 더 빠른 방법으로 보내드릴게요 🙏',
    E'[Delivery option]\n' || case when s then 'Lalamove (outside courier) may take longer because riders are hard to book, so our' else 'Our' end
      || E' staff would like to bring your order together with a nearby delivery. Is that okay? The rider may stop at another delivery first.\n\n🛵 Nearby delivery is okay → reply "Yes"\n🚚 You prefer Lalamove → reply "Lalamove"\n\nIf we do not hear from you within 3 minutes, we will send it the faster way 🙏']
  from (select public.yearend_rider_season(p_at) s) x
$$;
revoke execute on function public.together_ask_msg_at(timestamptz) from public, anon, authenticated;
create or replace function public.together_ask_msg() returns text[]
language sql stable set search_path = public as $$ select public.together_ask_msg_at(now()) $$;
