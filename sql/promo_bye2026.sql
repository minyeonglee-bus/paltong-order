-- 🎆 Good bye 2026 이벤트 (사장님 2026-12-18)
-- 기간: 12/31 하루 (00:00 ~ 23:59:59 마닐라, 주문 들어간 시각 기준)
-- 대상: 웹 주문만 (source = 'web', 채널 없음) — 배달K · 전화 · 메세지 · 홀 주문 제외
-- 조건: 배달비 미포함 음식 금액(subtotal) ₱1,000 이상
--   배달: 5% 할인(최대 ₱500)  또는  계란찜 서비스 1개 — 손님이 주문 화면에서 고름
--   픽업: 15% 할인(최대 ₱500)
-- 할인율은 (음식 금액 - 쿠폰 할인) 기준. 할인은 store_discount / 라벨 'Good bye 2026' 으로 들어감
--   (라벨에 '숫자%' 를 넣지 않음 — 넣으면 관리자 메뉴 수정 때 최대 ₱500 없이 다시 계산돼 버림)
-- 계란찜: 손님 화면이 items 에 promo='bye26egg' 줄을 보내면, 여기서 서비스 줄(₱0, svc)로 정리함
-- items 가 바뀔 때(관리자 메뉴 수정)마다 다시 계산. 직원이 직접 넣은 다른 매장 할인은 건드리지 않음.
-- 끝나면 그대로 둬도 됨 (기간 밖이면 아무것도 안 함). 지우려면: drop trigger orders_promo_bye2026 on public.orders;

create or replace function public.promo_bye2026_apply(o public.orders)
returns public.orders
language plpgsql
stable
as $function$
declare
  c_label constant text := 'Good bye 2026';
  v_at timestamptz := coalesce(o.created_at, now());
  v_has boolean; v_on boolean; v_egg boolean := false; v_mine boolean; v_pickup boolean;
  v_out jsonb := '[]'::jsonb; e jsonb; v_pct int;
begin
  if o.items is null or jsonb_typeof(o.items) <> 'array' then return o; end if;
  v_has := exists (select 1 from jsonb_array_elements(o.items) x where coalesce(x->>'promo', '') = 'bye26egg');
  v_on := v_at >= timestamptz '2026-12-31 00:00+08' and v_at < timestamptz '2027-01-01 00:00+08'
          and coalesce(o.source, '') = 'web' and coalesce(o.channel, '') = ''
          and coalesce(o.subtotal, 0) >= 1000;
  v_mine := o.store_discount_label is null or o.store_discount_label = c_label or coalesce(o.store_discount, 0) = 0;
  if not v_on and not v_has and coalesce(o.store_discount_label, '') <> c_label then return o; end if;

  v_pickup := coalesce(o.order_type, 'delivery') = 'pickup';
  for e in select value from jsonb_array_elements(o.items) loop
    if coalesce(e->>'promo', '') = 'bye26egg' then v_egg := true; continue; end if;
    v_out := v_out || jsonb_build_array(e);
  end loop;

  if not v_on or v_pickup or not v_mine then v_egg := false; end if;
  if v_egg then
    v_out := v_out || jsonb_build_array(jsonb_build_object(
      'id', 'gyeranjjim', 'name', '계란찜 (Good bye 2026 서비스)', 'en', 'Gyeran Jjim (Good bye 2026 FREE)',
      'qty', 1, 'unitPrice', 0, 'opts', '[]'::jsonb, 'svc', true, 'origUnit', 220, 'promo', 'bye26egg'));
  end if;
  o.items := v_out;

  if v_mine then
    v_pct := case when not v_on or v_egg then 0 when v_pickup then 15 else 5 end;
    if v_pct > 0 then
      o.store_discount := least(500, floor(greatest(0, o.subtotal - coalesce(o.discount, 0)) * v_pct / 100.0)::int);
      o.store_discount_label := c_label;
    elsif o.store_discount_label = c_label then
      o.store_discount := 0; o.store_discount_label := null;
    end if;
  end if;
  return o;
end $function$;

create or replace function public.orders_promo_bye2026()
returns trigger
language plpgsql
as $function$
declare r public.orders;
begin
  r := public.promo_bye2026_apply(new);
  new.items := r.items; new.store_discount := r.store_discount; new.store_discount_label := r.store_discount_label;
  return new;
end $function$;

drop trigger if exists orders_promo_bye2026 on public.orders;
create trigger orders_promo_bye2026 before insert or update of items on public.orders
  for each row execute function public.orders_promo_bye2026();
