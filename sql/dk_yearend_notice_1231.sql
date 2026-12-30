-- ❌ 취소됨 (사장님 12/31 01:57): 예약 해제, 손님에게 나간 것 없음. 다시 실행하지 말 것
-- 12/31 07:50 배달K 최근 24시간 대화방에 영업시간·BYE2026 쿠폰 안내 한 번 (사장님 12/31)
-- 취소: select cron.unschedule('paltong-dk-yearend-1231');
create or replace function public.dk_yearend_notice_run(p_dry boolean default false)
returns jsonb language plpgsql security definer set search_path to 'public'
as $f$
declare v_refs text[];
  v_body constant text := E'🔔 📢 오늘(12/31) 영업시간 안내\n• 주문 시작: 오후 3시\n• 배달·픽업 시작: 오후 5시\n• 라스트오더: 1/1 새벽 4시 30분 (마감 5시)\n• 1/1(금)은 휴무입니다\n\n🎟 12/31 쿠폰: BYE2026\n₱1,000 이상 주문 시 (배달비 제외)\n• 픽업: 15% 할인\n• 배달: 5% 할인 또는 계란찜 서비스\n최대 ₱500 할인, 다른 쿠폰과 중복 불가\n👉 https://paltong-order.com\n\n2026년 한 해 감사했습니다. 새해 복 많이 받으세요 🙏';
begin
  if not p_dry and not (now() >= timestamptz '2026-12-31 07:49+08' and now() < timestamptz '2026-12-31 08:30+08') then
    return jsonb_build_object('skipped', 'time');
  end if;
  with c as (
    select coalesce((select s.dk_id from public.dk_order_sync s where s.order_id = o.id limit 1),
                    substring(coalesce(o.memo, '') from 'DK 주문아이디 ([0-9]+)'),
                    substring(trim(coalesce(o.cust_name, '')) from '^([0-9]{6,})$')) as ref,
           right(regexp_replace(coalesce(o.cust_phone, ''), '\D', '', 'g'), 10) as ph, o.created_at as at
      from public.orders o
     where o.source = 'external' and o.channel = 'DK' and o.status <> 'cancelled' and o.created_at > now() - interval '24 hours'
    union all
    select a.ref, '', a.updated_at from public.ai_dk_state a
     where a.ref ~ '^[0-9]{6,8}$' and a.updated_at > now() - interval '24 hours'
       and not exists (select 1 from public.dk_order_sync s join public.orders o on o.id = s.order_id where s.dk_id = a.ref and o.status = 'cancelled')
  ), r as (   -- 방마다 한 번
    select ref, max(ph) as ph, max(at) as at from c where ref is not null group by ref
  ), u as (   -- 같은 손님(전화번호)은 가장 최근 방 하나만
    select distinct on (case when length(ph) = 10 then ph else ref end) ref, at from r order by case when length(ph) = 10 then ph else ref end, at desc
  )
  select coalesce(array_agg(ref order by at desc), '{}') into v_refs from u
   where not exists (select 1 from public.dk_outbox b where b.dk_ref = u.ref and b.body like '🔔 📢 오늘(12/31) 영업시간 안내%');
  if p_dry then return jsonb_build_object('refs', v_refs, 'body', v_body); end if;
  -- tries 17: 닫힌 방(no_room)은 3번만 시도하고 포기 → 다른 안내가 밀리지 않게
  insert into public.dk_outbox(dk_ref, body, tries) select x, v_body, 17 from unnest(v_refs) x;
  return jsonb_build_object('queued', cardinality(v_refs));
end $f$;
revoke all on function public.dk_yearend_notice_run(boolean) from public, anon, authenticated;
-- select cron.schedule('paltong-dk-yearend-1231', '50 23 30 12 *', 'select public.dk_yearend_notice_run()');
