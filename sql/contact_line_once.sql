-- 🔁 담당·기사 연락처 줄은 한 주문에 한 번만 (사장님 12/13)
-- 전에는 접수·조리·배정·출발·곧 도착·도착 안내마다 "— 🙋 담당 … / — 🛵 기사 …" 줄이 매번 똑같이 붙었음.
-- 이제 이 주문에 이미 보낸 줄(배달K 채팅 dk_outbox · 웹 주문 채팅 chat_messages)은 다시 안 붙임.
-- 담당 직원이나 기사가 바뀌면 줄 내용이 달라지므로 새 줄은 그대로 한 번 나감.
create or replace function public.order_contact_line(p_order uuid) returns text[]
language plpgsql stable security definer set search_path = public as $$
declare o public.orders; r public.riders; ph text; rn text; rp text; ll boolean := false;
  kos text[] := '{}'; ens text[] := '{}'; ko text := ''; en text := ''; i int; th uuid;
begin
  select * into o from public.orders where id = p_order;
  if not found or o.source = 'dine' or (o.source = 'external' and coalesce(o.channel, '') <> 'DK') then return array['', '']; end if;
  select nullif(trim(store_phone), '') into ph from public.shop_settings where id = 1;
  if o.staff_name is not null or ph is not null then
    kos := kos || ('— ' || coalesce('🙋 담당 ' || o.staff_name, '빨통') || coalesce(' · ☎ ' || ph, ''));
    ens := ens || ('— ' || coalesce('🙋 Staff ' || o.staff_name, 'PAL TONG') || coalesce(' · ☎ ' || ph, ''));
  end if;
  if coalesce(o.order_type, 'delivery') <> 'pickup' then
    if o.rider_id is not null then
      select * into r from public.riders where user_id = o.rider_id;
      if found then rn := r.name; rp := nullif(trim(r.phone), ''); end if;
    elsif nullif(trim(o.ll_driver_name), '') is not null then
      rn := trim(o.ll_driver_name); rp := nullif(trim(o.ll_driver_phone), ''); ll := true;
    end if;
    if rn is not null then
      kos := kos || ('— 🛵 ' || case when ll then '라라무브 기사 ' else '기사 ' end || rn || coalesce(' · ☎ ' || rp, ''));
      ens := ens || ('— 🛵 ' || case when ll then 'Lalamove rider ' else 'Rider ' end || rn || coalesce(' · ☎ ' || rp, ''));
    end if;
  end if;
  select id into th from public.chat_threads where order_id = p_order;
  for i in 1 .. coalesce(array_length(kos, 1), 0) loop
    -- 이미 보낸 줄이면 건너뜀
    if exists (select 1 from public.dk_outbox where order_id = p_order and position(kos[i] in body) > 0)
       or (th is not null and exists (select 1 from public.chat_messages where thread_id = th
             and (position(kos[i] in coalesce(body, '')) > 0 or position(ens[i] in coalesce(body_en, '')) > 0))) then
      continue;
    end if;
    ko := ko || E'\n' || kos[i];
    en := en || E'\n' || ens[i];
  end loop;
  return array[ko, en];
end $$;
