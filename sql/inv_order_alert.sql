-- 2026-12-04 재고 주문 알림 (사장님 요청)
-- 한국구매(korea, korea_drink) 외 품목이 부족해질 때마다 직원에게 "🛒 주문하세요" 푸시.
-- 직원이 재고 화면에서 "✓ 주문함" 누르면 ordered_at/by 기록 → 📥 입고 들어오면 자동으로 지움.
-- 한국구매 품목은 "사장님 한국 구매" 로만 알림 (직원 주문 X).

alter table public.inv_items
  add column if not exists ordered_at timestamptz,
  add column if not exists ordered_by text;

create or replace function public.inv_is_korea(p_cat text) returns boolean
language sql immutable as $$ select coalesce(p_cat, '') in ('korea', 'korea_drink') $$;

create or replace function public.inv_moves_apply()
 returns trigger
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare i record; old_q numeric; new_q numeric; pcs text; kr boolean; qtxt text;
begin
  if tg_op = 'INSERT' then
    update inv_items set qty = qty + new.delta, updated_at = now(),
        -- 📥 입고 들어오면 '주문함' 표시 지움 (주문 끝)
        ordered_at = case when new.kind = 'in' and new.delta > 0 then null else ordered_at end,
        ordered_by = case when new.kind = 'in' and new.delta > 0 then null else ordered_by end
      where id = new.item_id
      returning name, name_ko, unit, use_unit, per_unit, low_at, qty, note, cat, ordered_at, ordered_by into i;
    new_q := i.qty; old_q := i.qty - new.delta;
    if i.low_at is not null and (
         (old_q > i.low_at and new_q <= i.low_at) or (old_q > 0 and new_q <= 0)) then
      begin
        kr := inv_is_korea(i.cat);
        pcs := case when i.per_unit is not null then ' (≈' || round(greatest(new_q, 0) * i.per_unit) || ' ' || coalesce(i.use_unit, '') || ')' else '' end;
        qtxt := coalesce(i.name_ko || ' · ', '') || '남은 양 ' || trim(to_char(round(greatest(new_q, 0), 1), 'FM999990.0')) || ' ' || i.unit || pcs
                || coalesce(' · ' || nullif(i.note, ''), '');
        if kr then
          perform push_send(
            case when new_q <= 0 then '❌ 재고 없음 No stock: ' else '📦 재고 부족 Low stock: ' end || i.name,
            qtxt || ' — 🇰🇷 사장님 한국 구매 · owner orders from Korea',
            'inv-' || new.item_id, 'msg');
        elsif i.ordered_at is not null then
          -- 이미 주문함: 부족 알림은 생략, 재고 없음만 알림
          if new_q <= 0 then
            perform push_send('❌ 재고 없음 No stock: ' || i.name,
              qtxt || ' — ✓ 주문함 · ordered' || coalesce(' (' || i.ordered_by || ')', ''),
              'inv-' || new.item_id, 'msg');
          end if;
        else
          perform push_send(
            case when new_q <= 0 then '❌🛒 재고 없음, 지금 주문하세요 · No stock, ORDER NOW: ' else '🛒 주문하세요 · Please order: ' end || i.name,
            qtxt || ' — 주문 후 재고 화면에서 ✓주문함 · tap ✓Ordered in Stock after ordering',
            'inv-' || new.item_id, 'msg');
        end if;
      exception when others then raise warning 'inventory push failed: %', sqlerrm;
      end;
    end if;
  elsif tg_op = 'DELETE' then
    update inv_items set qty = qty - old.delta, updated_at = now() where id = old.item_id;
  end if;
  return null;
end $function$;

-- ☑️ 주문필요 체크(치킨 소스 등): 체크하면 주문 푸시, 해제하면 '주문함' 지움
create or replace function public.inv_items_flag_notify()
 returns trigger
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
begin
  if coalesce(old.need_order, false) and not coalesce(new.need_order, false) then
    new.ordered_at := null; new.ordered_by := null;
  end if;
  if coalesce(new.need_order, false) and not coalesce(old.need_order, false) then
    new.ordered_at := null; new.ordered_by := null;
    begin
      if inv_is_korea(new.cat) then
        perform push_send('📦 주문필요 Need: ' || new.name, coalesce(new.name_ko || ' · ', '') || '🇰🇷 사장님 한국 구매 · owner orders from Korea', 'inv-' || new.id, 'msg');
      else
        perform push_send('🛒 주문하세요 · Please order: ' || new.name,
          coalesce(new.name_ko || ' · ', '') || coalesce(new.counted_by || ' 체크 · ', '') || '주문 후 재고 화면에서 ✓주문함 · tap ✓Ordered after ordering',
          'inv-' || new.id, 'msg');
      end if;
    exception when others then raise warning 'inventory push failed: %', sqlerrm;
    end;
  end if;
  return new;
end $function$;

drop trigger if exists inv_items_flag_notify on public.inv_items;
create trigger inv_items_flag_notify before update of need_order on public.inv_items
  for each row execute function public.inv_items_flag_notify();

-- 🧀 치즈 슬라이스: 팩 → 장(slice) 단위, 10장 남으면 알림 (12/4 사장님 요청)
-- 지난 기록(inv_moves)도 ×100 으로 바꿔서 기록·주문 재계산이 장 단위로 맞게
update public.inv_items set
  qty = qty * 100, low_at = 10, unit = 'slice', use_unit = null, per_unit = null,
  note = 'Count SLICES (1 pack = 100) · cheese menu = 2 slices · add-on = 2 each / 장 단위로 세기 (1팩 = 100장) · 치즈 메뉴 2장 · 치즈 추가 2장씩',
  updated_at = now()
where id = 'cheese_slice' and unit = 'pack';
update public.inv_moves set delta = delta * 100, counted = counted * 100
where item_id = 'cheese_slice' and exists (select 1 from public.inv_items where id = 'cheese_slice' and unit = 'slice' and updated_at > now() - interval '1 minute');
