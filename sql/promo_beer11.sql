-- 🍺 생맥 1+1 이벤트 (사장님 2026-12-04)
-- 기간: 12/4(금) 00:00 ~ 12/6(일) 23:59:59 마닐라. 배달K(DK) 주문 제외. 홀 · 배달 · 웹 · 전화 주문 모두 적용.
-- 가격은 손대지 않음: 홀은 홀 가격, 배달은 배달 가격 그대로 받고, 같은 수량만큼 '생맥주 1+1 무료' 서비스 줄(svc, ₱0)을 자동으로 붙임.
-- 주문 items 가 들어오거나 바뀔 때마다 무료 줄을 지우고 다시 계산 (생맥 잔 수가 바뀌면 무료 잔 수도 따라감).
-- 주문서 · 영수증 · 관리자 화면에는 기존 서비스 줄처럼 [서비스 SERVICE] ... FREE 로 표시됨.
-- 끝나면 그대로 둬도 됨 (기간 밖이면 아무것도 안 함). 지우려면: drop trigger orders_promo_beer11 on public.orders;

CREATE OR REPLACE FUNCTION public.orders_promo_beer11()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
declare
  v_at timestamptz := coalesce(new.created_at, now());
  e jsonb; v_out jsonb := '[]'::jsonb; v_tpl jsonb; v_paid int := 0; v_unit int := 0; q int; u int;
begin
  if new.items is null or jsonb_typeof(new.items) <> 'array' then return new; end if;
  if not exists (select 1 from jsonb_array_elements(new.items) x where x->>'id' = 'draftbeer') then return new; end if;
  for e in select value from jsonb_array_elements(new.items) loop
    if coalesce(e->>'promo','') = 'beer11' then continue; end if;
    v_out := v_out || jsonb_build_array(e);
    if e->>'id' = 'draftbeer' and not coalesce((e->>'svc')::boolean, false) then
      q := round(coalesce((e->>'qty')::numeric, 0))::int;
      u := round(coalesce((e->>'unitPrice')::numeric, 0))::int;
      if u > 0 and q > 0 then
        v_paid := v_paid + q; v_unit := greatest(v_unit, u);
        if v_tpl is null then v_tpl := e; end if;
      end if;
    end if;
  end loop;
  -- 기간: 12/4(금) 00:00 ~ 12/6(일) 23:59:59 마닐라 (사장님 12/4: 일요일 밤 11시59분까지)
  if v_at >= timestamptz '2026-12-04 00:00+08' and v_at < timestamptz '2026-12-07 00:00+08'
     and coalesce(new.channel, '') <> 'DK' and v_paid > 0 then
    v_out := v_out || jsonb_build_array(
      (v_tpl - 'priceByAdmin' - 'priceOrig' - 'byAdmin' - 'added' - 'added_at' - 'dinePx')
      || jsonb_build_object('qty', v_paid, 'unitPrice', 0, 'svc', true, 'origUnit', v_unit,
                            'promo', 'beer11', 'name', '생맥주 1+1 무료', 'en', 'Draft beer 1+1 FREE'));
  end if;
  if v_out = new.items then return new; end if;
  new.items := v_out;
  return new;
end $function$;

drop trigger if exists orders_promo_beer11 on public.orders;
create trigger orders_promo_beer11 before insert or update of items on public.orders
  for each row execute function public.orders_promo_beer11();
