-- =====================================================================
-- 🔄 재고 전체 리셋 + 실제 카운트 + 📸 바뀐 제품 사진 보고 (사장님 2026-12-20)
--  · 2026-12-20 오전 8:00 (마닐라) = 12/20 00:00 UTC (사장님: 12/20 오전 8시) 에 모든 재고(체크박스 품목 제외)를 0 으로 → counted_at 비움 = "아직 안 셈"
--  · 직원이 실사 칸에서 실제로 센 숫자를 넣으면 그 숫자가 재고 (첫 카운트라 차이 이유·입고 확인 안 물음)
--  · 리셋하면서 부족/없음 푸시가 수십 개 가지 않게 이 리셋 동안만 푸시 끔
--  · 제품이 바뀌었으면(브랜드·크기·묶음 수·안 씀·목록에 없음) 사진 + 설명 → inv_reports, 사장님 푸시
-- =====================================================================

alter table public.inv_settings add column if not exists recount_at timestamptz;

-- 재고 움직임 → qty 반영 + 부족 푸시 (기존과 같음, paltong.inv_quiet = '1' 이면 푸시만 안 보냄)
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
    if i.low_at is not null and coalesce(current_setting('paltong.inv_quiet', true), '') <> '1' and (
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

-- 전체 리셋: 숫자로 세는 품목 전부 0, '아직 안 셈'으로
create or replace function public.inv_reset_all(p_note text default '🔄 전체 리셋 → 실제로 다시 세기 · Full reset → recount') returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  perform set_config('paltong.inv_quiet', '1', true);
  insert into inv_moves(item_id, delta, kind, by_name, note)
  select id, -qty, 'adjust', 'System', p_note from inv_items
  where active and coalesce(count_mode, '') <> 'flag' and qty <> 0;
  get diagnostics n = row_count;
  update inv_items set counted_at = null, counted_by = null, updated_at = now()
  where active and coalesce(count_mode, '') <> 'flag';
  update inv_settings set recount_at = now() where id = 1;
  perform set_config('paltong.inv_quiet', '', true);
  begin
    perform push_send('🔄 재고 리셋 · Stock reset to 0',
      '모든 재고를 실제로 세서 ✍️ 실사에 넣어주세요. 바뀐 제품은 📸 사진 · Count EVERYTHING in ✍️ Count. Changed product → 📸 photo', 'inv-reset', 'msg');
  exception when others then null; end;
  return n;
end $$;
revoke all on function public.inv_reset_all(text) from public, anon, authenticated;

-- 12/20 08:00 마닐라 한 번만 (돌고 나면 스스로 지움)
create or replace function public.inv_reset_once_1220() returns void language plpgsql security definer set search_path = public as $$
begin
  if now() >= timestamptz '2026-12-19 23:59:00+00' and now() < timestamptz '2026-12-20 06:00:00+00' then
    perform inv_reset_all();
  end if;
  perform cron.unschedule('paltong-inv-reset-1220');
end $$;
revoke all on function public.inv_reset_once_1220() from public, anon, authenticated;
select cron.unschedule('paltong-inv-reset-1220') where exists (select 1 from cron.job where jobname = 'paltong-inv-reset-1220');
select cron.schedule('paltong-inv-reset-1220', '0 0 20 12 *', 'select public.inv_reset_once_1220()');

-- 📸 바뀐 제품 보고
create table if not exists public.inv_reports (
  id         bigserial primary key,
  item_id    text references public.inv_items(id) on delete set null,   -- null = 목록에 없는 물건
  item_name  text,
  kind       text not null,          -- brand | size | pack | unused | new | other
  note       text,
  photo_path text not null,          -- storage 'inventory' 버킷
  counted    text,                   -- 센 양 (직원이 적은 그대로)
  by_name    text,
  created_at timestamptz not null default now(),
  done_at    timestamptz,
  done_by    text
);
create index if not exists inv_reports_open on public.inv_reports(created_at desc) where done_at is null;
alter table public.inv_reports enable row level security;
drop policy if exists inv_reports_admin on public.inv_reports;
create policy inv_reports_admin on public.inv_reports for all using (is_admin()) with check (is_admin());

create or replace function public.inv_report_add(p_item text, p_name text, p_kind text, p_note text, p_path text, p_counted text, p_by text)
returns bigint language plpgsql security definer set search_path = public as $$
declare rid bigint; nm text;
begin
  if not is_admin() then raise exception 'not_admin'; end if;
  if coalesce(p_path, '') = '' then raise exception 'photo_required'; end if;
  select coalesce(p_name, name) into nm from inv_items where id = p_item;
  nm := coalesce(nm, p_name, '?');
  insert into inv_reports(item_id, item_name, kind, note, photo_path, counted, by_name)
  values (nullif(p_item, ''), nm, coalesce(nullif(p_kind, ''), 'other'), nullif(trim(p_note), ''), p_path, nullif(trim(p_counted), ''), p_by)
  returning id into rid;
  begin
    perform push_send('📸 제품 바뀜 · Product changed: ' || nm,
      coalesce(p_by || ' · ', '') || coalesce(nullif(trim(p_note), ''), p_kind) || ' — 재고 화면에서 사진 확인 · see photo in Stock', 'inv-rep-' || rid, 'msg');
  exception when others then null; end;
  return rid;
end $$;
revoke all on function public.inv_report_add(text, text, text, text, text, text, text) from public, anon;

-- 사진 버킷 (비공개, 6MB)
insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('inventory', 'inventory', false, 6291456, array['image/jpeg','image/png','image/webp'])
on conflict (id) do nothing;
drop policy if exists inventory_admin_insert on storage.objects;
create policy inventory_admin_insert on storage.objects for insert to authenticated with check (bucket_id = 'inventory' and public.is_admin());
drop policy if exists inventory_admin_select on storage.objects;
create policy inventory_admin_select on storage.objects for select to authenticated using (bucket_id = 'inventory' and public.is_admin());
