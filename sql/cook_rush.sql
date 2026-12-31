-- 🔥 주문 폭주 안내 (사장님 12/31 22:13): 켜면 모든 조리시간 안내가 "N시간 이상". 남은 주문 + 다이닝이 1개 이하가 되면 저절로 꺼지고 평소 기준으로 돌아감
-- 켜기: insert into cook_rush(hours, stop_at) values (2, 1, ...) · 끄기: update cook_rush set off_at = now() where off_at is null
-- 남은 수 = 조리 안 끝난 배달·포장 주문(예약 제외) + 음식이 들어간 지 1시간 안 된 매장 테이블
create table if not exists public.cook_rush (
  id bigint generated always as identity primary key,
  hours int not null check (hours between 1 and 5),
  stop_at_count int not null default 1,
  on_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '12 hours',
  off_at timestamptz
);
alter table public.cook_rush enable row level security;
revoke all on public.cook_rush from anon, authenticated;

create or replace function public.cook_open_count() returns integer
language sql stable security definer set search_path = public as $$
  with drinks as (
    select i->>'id' as id from public.menu_config m, jsonb_array_elements(m.data) c, jsonb_array_elements(c->'items') i where c->>'cat' ~ '주류|음료'
  )
  select count(*)::int from public.orders o
   where o.status = 'confirmed' and o.scheduled_at is null and (
     (o.order_prefix <> 'T' and o.cooked_at is null and o.created_at > now() - interval '6 hours')
     or (o.order_prefix = 'T' and o.created_at > now() - interval '12 hours' and exists (
       select 1 from jsonb_array_elements(to_jsonb(o.items)) l
        where coalesce(nullif(l->>'added_at', '')::timestamptz, o.created_at) > now() - interval '1 hour'
          and coalesce(l->>'svc', '') <> 'true' and coalesce(l->>'id', '') not in (select id from drinks where id is not null))))
$$;
create or replace function public.cook_rush_hours() returns integer
language sql stable security definer set search_path = public as $$
  select coalesce((select r.hours from public.cook_rush r where r.off_at is null and r.expires_at > now() and public.cook_open_count() > r.stop_at_count order by r.id desc limit 1), 0)
$$;
create or replace function public.cook_rush_tick() returns void
language sql security definer set search_path = public as $$
  update public.cook_rush set off_at = now() where off_at is null and (expires_at <= now() or public.cook_open_count() <= stop_at_count)
$$;
revoke execute on function public.cook_open_count(), public.cook_rush_hours(), public.cook_rush_tick() from public, anon, authenticated;

-- cooking_ahead: 폭주 중이면 900 + 시간 (902 = 2시간 이상), 아니면 지금까지처럼 앞 주문 수
do $m$
declare s text; n text;
begin
  s := pg_get_functiondef('public.cooking_ahead(uuid)'::regprocedure);
  if s not like '%cook_rush_hours%' then
    n := replace(s, 'select count(*)::int from public.orders o, own', 'select case when public.cook_rush_hours() > 0 then 900 + public.cook_rush_hours() else count(*)::int end from public.orders o, own');
    if n = s then raise exception 'ahead anchor'; end if;
    execute n;
  end if;
  s := pg_get_functiondef('public.orders_cook_eta_notify()'::regprocedure);
  if s not like '%n > 900%' then
    n := replace(replace(s, $a$case when n >= 3 then '1시간 이상'$a$, $a$case when n > 900 then (n - 900) || '시간 이상' when n >= 3 then '1시간 이상'$a$),
      $a$case when n >= 3 then '1 hour or more'$a$, $a$case when n > 900 then (n - 900) || ' hours or more' when n >= 3 then '1 hour or more'$a$);
    if n not like '%시간 이상'' when n >= 3%' or n not like '%hours or more%' then raise exception 'eta anchor'; end if;
    execute n;
  end if;
end $m$;
-- 12/31 22:13 켬 (1/1 08:00 이후엔 무조건 꺼짐)
-- insert into public.cook_rush(hours, stop_at_count, expires_at) values (2, 1, timestamptz '2027-01-01 08:00+08');
-- select cron.schedule('paltong-cook-rush', '* * * * *', 'select public.cook_rush_tick()');

-- 웹 주문 화면의 "약 40분 후 도착 예정"도 폭주 중에는 120분 이상으로
create or replace function public.orders_rush_eta() returns trigger
language plpgsql security definer set search_path = public as $$
declare h int;
begin
  if new.eta_min is null or coalesce(new.source, 'web') <> 'web' or new.status in ('done', 'cancelled', 'delivering') or new.scheduled_at is not null then return new; end if;
  begin
    h := public.cook_rush_hours();
    if h > 0 then new.eta_min := greatest(new.eta_min, h * 60); end if;
  exception when others then null;
  end;
  return new;
end $$;
revoke execute on function public.orders_rush_eta() from public, anon, authenticated;
create or replace trigger orders_rush_eta before insert or update of eta_min on public.orders for each row execute function public.orders_rush_eta();
