-- 📤 웹 자동 안내를 배달K 주문 채팅에도 (사장님 12/3)
-- chat_bot_post2 로 나가는 모든 자동 안내(접수·조리·기사 배정·배송 출발·도착·완료·추적 링크 등)가
-- 배달K 주문이면 dk_outbox 에 쌓이고, 매장 PC 확장 프로그램(DK 연결 1.5)이 배달K 주문 채팅방에 보냄.
-- 배달K 손님에게 안 맞는 안내는 뺌: 💳 입금 요청 · 💰 입금 확인(배달K 앱에서 결제) · "주문 화면" 줄(우리 사이트 화면 안내).
-- + 📞 새 배달 주문 연락처가 필리핀 번호가 아니면 "도착 시 연락받을 필리핀 번호" 자동 요청 (웹·배달K 공통, 포장·매장 제외)

create table if not exists public.dk_outbox (
  id bigserial primary key,
  dk_ref text not null,
  order_id uuid,
  body text not null,
  created_at timestamptz not null default now(),
  taken_at timestamptz,
  tries int not null default 0,
  sent_at timestamptz,
  error text
);
create index if not exists dk_outbox_pending on public.dk_outbox (created_at) where sent_at is null;
alter table public.dk_outbox enable row level security;
drop policy if exists dk_outbox_admin_read on public.dk_outbox;
create policy dk_outbox_admin_read on public.dk_outbox for select using (public.is_admin());

-- 배달K 주문에도 담당 직원·가게 번호·기사 줄을 붙임 (매장 테이블 주문만 제외)
create or replace function public.order_contact_line(p_order uuid) returns text[]
language plpgsql stable security definer set search_path = public as $$
declare o public.orders; r public.riders; ph text; ko text := ''; en text := ''; rn text; rp text; ll boolean := false;
begin
  select * into o from public.orders where id = p_order;
  if not found or o.source = 'dine' or (o.source = 'external' and coalesce(o.channel, '') <> 'DK') then return array['', '']; end if;
  select nullif(trim(store_phone), '') into ph from public.shop_settings where id = 1;
  if o.staff_name is not null or ph is not null then
    ko := E'\n— ' || coalesce('🙋 담당 ' || o.staff_name, '빨통') || coalesce(' · ☎ ' || ph, '');
    en := E'\n— ' || coalesce('🙋 Staff ' || o.staff_name, 'PAL TONG') || coalesce(' · ☎ ' || ph, '');
  end if;
  if coalesce(o.order_type, 'delivery') <> 'pickup' then
    if o.rider_id is not null then
      select * into r from public.riders where user_id = o.rider_id;
      if found then rn := r.name; rp := nullif(trim(r.phone), ''); end if;
    elsif nullif(trim(o.ll_driver_name), '') is not null then
      rn := trim(o.ll_driver_name); rp := nullif(trim(o.ll_driver_phone), ''); ll := true;
    end if;
    if rn is not null then
      ko := ko || E'\n— 🛵 ' || case when ll then '라라무브 기사 ' else '기사 ' end || rn || coalesce(' · ☎ ' || rp, '');
      en := en || E'\n— 🛵 ' || case when ll then 'Lalamove rider ' else 'Rider ' end || rn || coalesce(' · ☎ ' || rp, '');
    end if;
  end if;
  return array[ko, en];
end $$;

create or replace function public.chat_bot_post2(p_order uuid, p_ko text, p_en text) returns void
language plpgsql security definer set search_path = public as $$
declare c text[]; o public.orders; v_ref text; v_body text;
begin
  select * into o from public.orders where id = p_order;
  if not found then return; end if;
  c := public.order_contact_line(p_order);
  if o.source = 'external' then
    if coalesce(o.channel, '') <> 'DK' then return; end if;
    -- 📤 배달K: 배달K 주문번호로 채팅 보낼 줄에 넣음
    v_ref := coalesce((select dk_id from public.dk_order_sync where order_id = o.id limit 1),
                      substring(coalesce(o.memo, '') from 'DK 주문아이디 ([0-9]+)'),
                      substring(trim(coalesce(o.cust_name, '')) from '^([0-9]{6,})$'));
    if v_ref is null or coalesce(trim(p_ko), '') = '' or p_ko ~ '^\s*(💳|💰)' then return; end if;
    select string_agg(l, E'\n') into v_body from regexp_split_to_table(p_ko || c[1], E'\n') l where l !~ '주문 화면';
    if coalesce(trim(v_body), '') = '' then return; end if;
    insert into public.dk_outbox(dk_ref, order_id, body) values (v_ref, o.id, '🔔 ' || trim(v_body));
    return;
  end if;
  perform public.chat_post_bi(public.chat_order_thread(p_order), 'bot', p_ko || c[1],
    case when coalesce(trim(p_en), '') = '' then p_en else p_en || c[2] end, true);
end $$;

-- 🏷 보낼 때 맨 아래에 [🤖 자동응답] 표시 (사장님 12/25) — 저장된 body 는 그대로라 중복 확인에 영향 없음
-- 확장 프로그램이 보낼 것 가져가기 (2분 안에 다시 안 가져가게 잠금, 20번 실패하면 포기)
-- human = 사장님이 직접 쓴 메시지 → 자동응답 표시 생략 (사장님 12/29)
alter table public.dk_outbox add column if not exists human boolean not null default false;
create or replace function public.dk_outbox_take(p_key text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_key text; v_res jsonb;
begin
  select key into v_key from public.dk_inbox_cfg where id = 1;
  if v_key is null or p_key is distinct from v_key then raise exception 'bad_key'; end if;
  update public.dk_inbox_cfg set last_bot_at = now() where id = 1;   -- 🔌 연결 확인 (dk_chat_watch.sql)
  -- 12/4 수정: UPDATE 들어간 WITH 는 return ( ... ) 안에 못 씀 (400 "must be at the top level") → select ... into
  with t as (
    select id from public.dk_outbox
     where sent_at is null and tries < 20 and created_at > now() - interval '6 hours'
       and (taken_at is null or taken_at < now() - interval '2 minutes')
     order by created_at limit 3 for update skip locked),
  u as (
    update public.dk_outbox d set taken_at = now(), tries = d.tries + 1 from t where d.id = t.id
    returning d.id, d.dk_ref, d.body, d.created_at, d.human)
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'ref', dk_ref, 'body', body || case when human then '' else E'\n[🤖 자동응답]' end) order by created_at), '[]'::jsonb)
    into v_res from u;
  return v_res;
end $$;

create or replace function public.dk_outbox_done(p_key text, p_id bigint, p_ok boolean, p_error text default null) returns void
language plpgsql security definer set search_path = public as $$
declare v_key text;
begin
  select key into v_key from public.dk_inbox_cfg where id = 1;
  if v_key is null or p_key is distinct from v_key then raise exception 'bad_key'; end if;
  update public.dk_outbox set sent_at = case when p_ok then now() end, error = p_error,
    taken_at = case when p_ok then taken_at else now() - interval '90 seconds' end   -- 실패하면 30초 뒤 다시
   where id = p_id;
end $$;
grant execute on function public.dk_outbox_take(text), public.dk_outbox_done(text, bigint, boolean, text) to anon, authenticated;

-- 📞 필리핀 번호 확인: 연락처·메모 어디에도 필리핀 휴대폰 번호가 없으면 요청
create or replace function public.has_ph_mobile(t text) returns boolean language sql immutable as $$
  select coalesce(t, '') ~ '(^|[^0-9])(\+?63[\s.-]?9|09)[0-9]{2}[\s.-]?[0-9]{3}[\s.-]?[0-9]{4}([^0-9]|$)'
      or coalesce(regexp_replace(t, '\D', '', 'g'), '') ~ '^(09[0-9]{9}|639[0-9]{9}|9[0-9]{9})$'
$$;
create or replace function public.orders_phone_check() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(new.order_type, 'delivery') = 'pickup' or new.source = 'dine' or coalesce(new.order_prefix, '') = 'T' then return new; end if;
  if new.source = 'external' and coalesce(new.channel, '') <> 'DK' then return new; end if;
  if public.has_ph_mobile(new.cust_phone) or public.has_ph_mobile(new.memo) then return new; end if;
  perform public.chat_bot_post2(new.id,
    '📞 배달 도착 시 기사님이 연락드릴 수 있도록 필리핀 휴대폰 번호(09XX XXX XXXX)를 남겨주세요. 감사합니다 🙏',
    '📞 Please send us a Philippine mobile number (09XX XXX XXXX) so our rider can reach you when they arrive. Thank you 🙏');
  return new;
end $$;
drop trigger if exists orders_phone_check on public.orders;
create trigger orders_phone_check after insert on public.orders for each row execute function public.orders_phone_check();
