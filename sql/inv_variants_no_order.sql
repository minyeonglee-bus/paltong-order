-- =====================================================================
-- 📸 바뀐 제품 → 자동으로 "(제품명)" + "(제품명) (changed)" 두 줄 (사장님 2026-12-20)
--   · 사진 보고(브랜드·크기·묶음·기타)가 올라오면 바뀐 제품 품목을 자동으로 만들고, 주문 차감(레시피)을 바뀐 제품으로 옮김
--   · 지금 쓰는 쪽(레시피 가진 쪽)이 0 이하면 다른 쪽에서 대신 빠짐 (sub_id)
--   · 기존 제품으로 돌아가면(📥 입고 들어오거나 📸 '원래 제품으로 돌아옴' 보고) 다시 기존 제품으로 차감
--   · 목록에 없는 물건 보고 → 새 품목 자동 생성
-- 🚫 주문예정없음 (no_order): 사장 비밀번호 필요. 주문할 것 목록·부족 푸시에서 빠짐
-- =====================================================================
alter table public.inv_items add column if not exists variant_of text references public.inv_items(id) on delete set null;
alter table public.inv_items add column if not exists base_sub text;     -- 원래 품목이 갖고 있던 대체 품목 (예: 156 → 157)
alter table public.inv_items add column if not exists no_order boolean not null default false;
alter table public.inv_items add column if not exists no_order_by text;
alter table public.inv_items add column if not exists no_order_at timestamptz;
alter table public.inv_reports add column if not exists made_item text;

-- 짝(원래·바뀐 것) 중 p_item 을 '지금 쓰는 것'으로: 레시피를 이쪽으로, 없으면 다른 쪽에서 대신
create or replace function public.inv_variant_use(p_item text) returns void language plpgsql security definer set search_path = public as $$
declare me inv_items; orig text; chg inv_items; other text;
begin
  select * into me from inv_items where id = p_item; if me.id is null then return; end if;
  orig := coalesce(me.variant_of, me.id);
  select * into chg from inv_items where variant_of = orig order by id limit 1;
  if chg.id is null then return; end if;
  other := case when p_item = orig then chg.id else orig end;
  update inv_recipes set item_id = p_item where item_id = other;
  update inv_items set sub_id = other, updated_at = now() where id = p_item;
  update inv_items set sub_id = chg.base_sub, updated_at = now() where id = other;
end $$;
revoke all on function public.inv_variant_use(text) from public, anon, authenticated;

-- 바뀐 제품 품목 만들기 (이미 있으면 그걸 씀) → 바뀐 쪽을 지금 쓰는 것으로
create or replace function public.inv_variant_make(p_orig text) returns text language plpgsql security definer set search_path = public as $$
declare o inv_items; nid text;
begin
  select * into o from inv_items where id = p_orig; if o.id is null then return null; end if;
  if o.variant_of is not null then perform inv_variant_use(o.id); return o.id; end if;   -- 이미 바뀐 제품 줄에 보고 → 그대로
  select id into nid from inv_items where variant_of = o.id order by id limit 1;
  if nid is null then
    nid := o.id || '_chg';
    while exists (select 1 from inv_items where id = nid) loop nid := nid || '2'; end loop;
    insert into inv_items(id, name, name_ko, cat, unit, per_unit, use_unit, qty, low_at, box_size, active, sort, note, count_mode, variant_of, base_sub)
    values (nid, o.name || ' (changed)', coalesce(o.name_ko || ' (변경)', null), o.cat, o.unit, o.per_unit, o.use_unit, 0, o.low_at, o.box_size, true, o.sort,
            '📸 바뀐 제품 · changed product (' || to_char(now() at time zone 'Asia/Manila', 'MM/DD') || ')', o.count_mode, o.id, o.sub_id);
  else
    update inv_items set active = true where id = nid;
  end if;
  perform inv_variant_use(nid);
  return nid;
end $$;
revoke all on function public.inv_variant_make(text) from public, anon, authenticated;

-- 📥 입고가 짝의 '안 쓰는 쪽'에 들어오면 그쪽으로 돌아감 (예: 원래 제품 다시 삼)
create or replace function public.inv_moves_variant_switch() returns trigger language plpgsql security definer set search_path = public as $$
declare it inv_items;
begin
  if new.kind = 'in' and new.delta > 0 then
    select * into it from inv_items where id = new.item_id;
    if (it.variant_of is not null or exists (select 1 from inv_items where variant_of = it.id))
       and not exists (select 1 from inv_recipes where item_id = it.id)
       and exists (select 1 from inv_recipes r join inv_items x on x.id = r.item_id where x.id = coalesce(it.variant_of, '') or x.variant_of = it.id) then
      perform inv_variant_use(it.id);
    end if;
  end if;
  return null;
end $$;
drop trigger if exists inv_moves_variant_switch on public.inv_moves;
create trigger inv_moves_variant_switch after insert on public.inv_moves for each row execute function public.inv_moves_variant_switch();

-- 📸 보고 (사진 필수) — 보고 종류에 따라 자동 처리
--   brand/size/pack/other → 바뀐 제품 줄 만들고 그쪽으로 / back → 원래 제품으로 / new → 새 품목 / unused → 보고만
drop function if exists public.inv_report_add(text, text, text, text, text, text, text);
create or replace function public.inv_report_add(p_item text, p_name text, p_kind text, p_note text, p_path text, p_counted text, p_by text, p_cat text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare rid bigint; nm text; k text := coalesce(nullif(p_kind, ''), 'other'); made text; it inv_items; nid text;
begin
  if not is_admin() then raise exception 'not_admin'; end if;
  if coalesce(p_path, '') = '' then raise exception 'photo_required'; end if;
  select * into it from inv_items where id = nullif(p_item, '');
  nm := coalesce(it.name, nullif(trim(p_name), ''), '?');
  if it.id is not null and k in ('brand', 'size', 'pack', 'other') then
    made := inv_variant_make(it.id);
  elsif it.id is not null and k = 'back' then
    made := coalesce(it.variant_of, it.id); perform inv_variant_use(made);
  elsif it.id is null and k = 'new' and nullif(trim(p_name), '') is not null then
    nid := 'new_' || substr(md5(random()::text || clock_timestamp()::text), 1, 8);
    insert into inv_items(id, name, cat, unit, qty, active, sort, note)
    values (nid, trim(p_name), coalesce(nullif(p_cat, ''), 'dry'), 'pcs', 0, true, 999, '📸 새 품목 · new item (' || to_char(now() at time zone 'Asia/Manila', 'MM/DD') || ')');
    made := nid;
  end if;
  insert into inv_reports(item_id, item_name, kind, note, photo_path, counted, by_name, made_item)
  values (it.id, nm, k, nullif(trim(p_note), ''), p_path, nullif(trim(p_counted), ''), p_by, made)
  returning id into rid;
  begin
    perform push_send('📸 제품 바뀜 · Product changed: ' || nm,
      coalesce(p_by || ' · ', '') || coalesce(nullif(trim(p_note), ''), k) || ' — 재고 화면에서 사진 확인 · see photo in Stock', 'inv-rep-' || rid, 'msg');
  exception when others then null; end;
  return jsonb_build_object('id', rid, 'made', made);
end $$;
revoke all on function public.inv_report_add(text, text, text, text, text, text, text, text) from public, anon;

-- 🚫 주문예정없음 (사장 비밀번호)
create or replace function public.inv_set_no_order(p_item text, p_on boolean, p_pin text, p_by text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'not_admin'; end if;
  if not public.price_pin_ok(p_pin) then perform pg_sleep(1); raise exception 'owner_pin_wrong'; end if;
  update inv_items set no_order = coalesce(p_on, false), no_order_by = case when p_on then p_by end, no_order_at = case when p_on then now() end,
         ordered_at = null, ordered_by = null, updated_at = now()
   where id = p_item;
  if not found then raise exception 'no_item'; end if;
end $$;
revoke all on function public.inv_set_no_order(text, boolean, text, text) from public, anon;
-- 직원이 표에서 직접 no_order 를 못 바꾸게 (비밀번호 함수로만)
create or replace function public.inv_items_guard_no_order() returns trigger language plpgsql as $$
begin
  if new.no_order is distinct from old.no_order and current_user not in ('postgres', 'supabase_admin') then
    raise exception 'owner_pin_required';
  end if;
  return new;
end $$;
drop trigger if exists inv_items_guard_no_order on public.inv_items;
create trigger inv_items_guard_no_order before update of no_order on public.inv_items for each row execute function public.inv_items_guard_no_order();


-- 🚫 주문예정없음 품목은 부족·없음 푸시 안 보냄
create or replace function public.inv_moves_apply() returns trigger language plpgsql security definer set search_path = public as $$
declare i record; old_q numeric; new_q numeric; pcs text; kr boolean; qtxt text;
begin
  if tg_op = 'INSERT' then
    update inv_items set qty = qty + new.delta, updated_at = now(),
        ordered_at = case when new.kind = 'in' and new.delta > 0 then null else ordered_at end,
        ordered_by = case when new.kind = 'in' and new.delta > 0 then null else ordered_by end
      where id = new.item_id
      returning name, name_ko, unit, use_unit, per_unit, low_at, qty, note, cat, ordered_at, ordered_by into i;
    new_q := i.qty; old_q := i.qty - new.delta;
    if i.low_at is not null and coalesce(current_setting('paltong.inv_quiet', true), '') <> '1'
       and not exists (select 1 from inv_items z where z.id = new.item_id and z.no_order) and (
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
end $$;

create or replace function public.inv_items_flag_notify() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if coalesce(old.need_order, false) and not coalesce(new.need_order, false) then
    new.ordered_at := null; new.ordered_by := null;
  end if;
  if coalesce(new.need_order, false) and not coalesce(old.need_order, false) then
    new.ordered_at := null; new.ordered_by := null;
    if not coalesce(new.no_order, false) then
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
  end if;
  return new;
end $$;
