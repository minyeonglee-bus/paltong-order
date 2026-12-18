-- 🍽 다이닝(홀) 전용 이벤트 (사장님 2026-12-19 포스터) — 12/30 까지
-- 기간: 12/19 영업일 ~ 12/30 영업일 (2026-12-19 08:00 ~ 2026-12-31 08:00 마닐라), 홀 주문(source = 'dine')만
-- ① 테이블 금액별 서비스 (테이블 = 홀 주문 1건, 각 1회)
--    음식+술 금액(subtotal, 얼리버드 가격 반영, PWD 등 매장 할인 전) ₱1,500 이상 → 계란찜 서비스
--    ₱2,500 이상 → 오뎅탕 서비스 (₱1,500 계란찜도 같이)
--    금액이 내려가면 서비스 줄도 빠짐. 서비스가 새로 붙으면 items_added_at 을 바꿔서 관리자 화면에 '메뉴 추가 — 주방 확인!' 알림이 뜸
-- ② 얼리버드 17:00 ~ 20:00 (메뉴를 담은 시각 기준: 줄의 added_at, 없으면 주문 시각)
--    생맥주 잔당 ₱200 + 1+1 (같은 수량 무료 서비스 줄) · 소주(참이슬/처음처럼) 병당 ₱200  (생맥 ₱200 은 사장님 12/19 추가)
--    생맥 ₱200 = 라이트 기준, 블랑카는 +₱60 그대로 (₱260). 직원이 가격을 직접 바꾼 줄(priceByAdmin)은 가격은 안 건드리고 1+1 만.
--    시간 체크: 마닐라 17:00:00 ~ 19:59:59 에 담은 줄만 (20:00 정각부터 정상가). 기간 밖 · 홀 주문 아니면 아무것도 안 함
-- items 가 들어오거나 바뀔 때마다 다시 계산. 끝나면 그대로 둬도 됨. 지우려면: drop trigger orders_promo_dine1230 on public.orders;

create or replace function public.orders_promo_dine1230()
returns trigger language plpgsql as $function$
declare
  c_start constant timestamptz := '2026-12-19 08:00+08';
  c_end   constant timestamptz := '2026-12-31 08:00+08';
  v_c timestamptz := coalesce(new.created_at, now());
  e jsonb; t timestamptz; q int; u int; v_pct int;
  v_out jsonb := '[]'::jsonb; v_beer jsonb := '[]'::jsonb; v_prev jsonb := '{}'::jsonb;
  v_old int := 0; v_new int := 0; v_sub int; v_added boolean := false;
  v_egg jsonb; v_odeng jsonb;
begin
  if coalesce(new.source, '') <> 'dine' or new.items is null or jsonb_typeof(new.items) <> 'array' then return new; end if;
  if v_c < c_start or v_c >= c_end then return new; end if;

  for e in select value from jsonb_array_elements(new.items) loop
    if coalesce(e->>'promo', '') in ('tier_egg', 'tier_odeng') then v_prev := v_prev || jsonb_build_object(e->>'promo', e); continue; end if;
    if coalesce(e->>'promo', '') = 'eb_beer' then continue; end if;
    t := coalesce(nullif(e->>'added_at', '')::timestamptz, v_c);
    q := round(coalesce((e->>'qty')::numeric, 0))::int;
    u := round(coalesce((e->>'unitPrice')::numeric, 0))::int;
    -- 소주 ₱200 (얼리버드)
    if public.promo_soju_line(e) then
      v_old := v_old + u * q;
      if coalesce(e->>'promo', '') = 'eb_soju' then
        u := coalesce(round((e->>'promoOrig')::numeric)::int, u);
        e := (e - 'promo' - 'promoOrig') || jsonb_build_object('unitPrice', u);
      end if;
      if t >= c_start and t < c_end and extract(hour from t at time zone 'Asia/Manila') between 17 and 19 and u > 200 then
        e := e || jsonb_build_object('unitPrice', 200, 'promo', 'eb_soju', 'promoOrig', u); u := 200;
      end if;
      v_new := v_new + u * q;
    end if;
    -- 생맥주 ₱200 (얼리버드, 라이트 ₱400 → ₱200 · 블랑카 ₱460 → ₱260)
    if e->>'id' = 'draftbeer' and not coalesce((e->>'svc')::boolean, false)
       and (not coalesce((e->>'priceByAdmin')::boolean, false) or coalesce(e->>'promo', '') = 'eb_beer200') then
      v_old := v_old + u * q;
      if coalesce(e->>'promo', '') = 'eb_beer200' then
        u := coalesce(round((e->>'promoOrig')::numeric)::int, u);
        e := (e - 'promo' - 'promoOrig') || jsonb_build_object('unitPrice', u);
      end if;
      if t >= c_start and t < c_end and extract(hour from t at time zone 'Asia/Manila') between 17 and 19 and u > 200 then
        e := e || jsonb_build_object('unitPrice', 200 + greatest(0, u - 400), 'promo', 'eb_beer200', 'promoOrig', u);
        u := 200 + greatest(0, u - 400);
      end if;
      v_new := v_new + u * q;
    end if;
    v_out := v_out || jsonb_build_array(e);
    -- 생맥주 1+1 (얼리버드)
    if e->>'id' = 'draftbeer' and not coalesce((e->>'svc')::boolean, false) and u > 0 and q > 0
       and t >= c_start and t < c_end and extract(hour from t at time zone 'Asia/Manila') between 17 and 19 then
      v_beer := v_beer || jsonb_build_array((e - 'priceByAdmin' - 'priceOrig' - 'promoOrig' - 'byAdmin' - 'added' - 'added_at' - 'dinePx' - 'edited_at' - 'edited_from' - 'edited_from_en' - 'edit_kitchen')
        || jsonb_build_object('qty', q, 'unitPrice', 0, 'svc', true, 'origUnit', u, 'promo', 'eb_beer',
                              'name', '생맥주 1+1 무료 (얼리버드)', 'en', 'Draft beer 1+1 FREE (early bird)'));
    end if;
  end loop;
  v_out := v_out || v_beer;

  v_sub := greatest(0, coalesce(new.subtotal, 0) + (v_new - v_old));

  -- 테이블 금액별 서비스
  if v_sub >= 1500 then
    v_egg := coalesce(v_prev->'tier_egg', jsonb_build_object('id', 'gyeranjjim', 'name', '계란찜 (테이블 ₱1,500 서비스)', 'en', 'Gyeran Jjim (₱1,500 table FREE)',
      'qty', 1, 'unitPrice', 0, 'opts', '[]'::jsonb, 'svc', true, 'origUnit', 220, 'promo', 'tier_egg', 'added', true, 'added_at', to_jsonb(now())));
    if not (v_prev ? 'tier_egg') then v_added := true; end if;
    v_out := v_out || jsonb_build_array(v_egg);
  end if;
  if v_sub >= 2500 then
    v_odeng := coalesce(v_prev->'tier_odeng', jsonb_build_object('id', 'odeng', 'name', '오뎅탕 (테이블 ₱2,500 서비스)', 'en', 'Odengtang (₱2,500 table FREE)',
      'qty', 1, 'unitPrice', 0, 'opts', '[]'::jsonb, 'svc', true, 'origUnit', 600, 'promo', 'tier_odeng', 'added', true, 'added_at', to_jsonb(now())));
    if not (v_prev ? 'tier_odeng') then v_added := true; end if;
    v_out := v_out || jsonb_build_array(v_odeng);
  end if;

  if v_out = new.items and v_new = v_old then return new; end if;
  new.items := v_out;
  if v_new <> v_old then
    new.subtotal := v_sub;
    new.discount := least(coalesce(new.discount, 0), new.subtotal);
    v_pct := nullif(substring(coalesce(new.store_discount_label, '') from '(\d+)%'), '')::int;
    if v_pct is not null then new.store_discount := floor(greatest(0, new.subtotal - coalesce(new.discount, 0)) * v_pct / 100.0);
    elsif new.store_discount is not null then new.store_discount := least(new.store_discount, greatest(0, new.subtotal - coalesce(new.discount, 0)));
    end if;
  end if;
  if v_added and tg_op = 'UPDATE' then new.items_added_at := now(); end if;
  return new;
end $function$;

drop trigger if exists orders_promo_dine1230 on public.orders;
create trigger orders_promo_dine1230 before insert or update of items on public.orders
  for each row execute function public.orders_promo_dine1230();
