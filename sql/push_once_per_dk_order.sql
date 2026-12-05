-- 같은 주문은 푸시 한 번만 (2026-12-05)
-- 배달K 주문은 크롬 확장이 먼저 "📥 배달K 새 주문 #DK번호" 푸시를 보내고,
-- 직원이 📥 DK에서 등록하면 orders INSERT 트리거가 "🔔 새 주문 New order" 푸시를 또 보냈음 (같은 주문 2번).
-- → 외부 주문의 이름 칸(DK 주문번호)이 최근 3일 dk_inbox 에 있으면 🔔 새 주문 푸시는 건너뜀.
--   (DK 푸시가 안 간 외부 주문, 웹·다이닝 주문은 그대로 한 번 울림)

CREATE OR REPLACE FUNCTION public.orders_push_notify()
 RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
declare v_amt text := '₱' || to_char(coalesce(new.total, new.subtotal), 'FM999,999');
begin
  if tg_op = 'INSERT' then
    if new.source = 'external' and exists (select 1 from public.dk_inbox
         where dk_id = trim(new.cust_name) and created_at > now() - interval '3 days') then
      return null;
    end if;
    perform public.push_send('🔔 새 주문 New order #' || new.order_no,
      new.cust_name || ' · ' || v_amt || case when new.order_type = 'pickup' then ' · 🏃 픽업' else '' end
        || case when new.scheduled_at is not null then ' · ⏰ ' || to_char(new.scheduled_at at time zone 'Asia/Manila', 'MM/DD HH24:MI') else '' end,
      'order-' || new.id, 'order');
  else
    if new.items_added_at is distinct from old.items_added_at and new.items_added_at is not null then
      perform public.push_send('➕ 추가 주문 Additional #' || new.order_no, new.cust_name || ' · 최종 ' || v_amt, 'add-' || new.id, 'add');
    end if;
    if new.status = 'receipt_submitted' and old.status is distinct from 'receipt_submitted' then
      perform public.push_send('🧾 영수증 도착 Receipt #' || new.order_no, new.cust_name || ' · ' || v_amt || ' — 확인해주세요', 'rc-' || new.id, 'order');
    end if;
    if new.extra_receipt_at is distinct from old.extra_receipt_at and new.extra_receipt_at is not null then
      perform public.push_send('🧾 추가 결제 영수증 #' || new.order_no, new.cust_name, 'xrc-' || new.id, 'add');
    end if;
  end if;
  return null;
end $function$;
