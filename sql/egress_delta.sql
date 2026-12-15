-- 2026-12-15 데이터 전송량(egress) 줄이기 — Supabase 무료 5GB 초과로 멈춘 뒤 추가
-- 화면이 이미 가진 줄의 지문(p_known = {id: 지문})을 보내면, 바뀐 줄만 돌려준다.
-- 반환: { c: [{ i, h, r }], g: [없어진 id] }  (바뀐 게 없으면 {"c":[],"g":[]})
-- 호출자 권한(RLS) 그대로 + 관리자만.
create or replace function public.admin_delta(p_kind text, p_arg text default null, p_known jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable security invoker set search_path to 'public' as $$
declare v jsonb; k jsonb := coalesce(p_known, '{}'::jsonb);
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  if p_kind = 'orders' then
    select jsonb_agg(to_jsonb(x)) into v from (select * from public.orders where created_at >= p_arg::timestamptz order by created_at desc limit 300) x;
  elsif p_kind = 'orders_day' then
    select jsonb_agg(to_jsonb(x)) into v from (select * from public.orders where order_date = p_arg::date order by created_at desc limit 1000) x;
  elsif p_kind = 'threads' then
    select jsonb_agg(to_jsonb(x)) into v from (
      select t.*, case when o.id is null then null else jsonb_build_object('order_no', o.order_no, 'status', o.status) end as orders
        from public.chat_threads t left join public.orders o on o.id = t.order_id order by t.last_at desc limit 100) x;
  elsif p_kind = 'prints' then
    select jsonb_agg(to_jsonb(x)) into v from (select id, label, created_at, printed_at, error, tries, payload, copies from public.print_jobs order by created_at desc limit 15) x;
  elsif p_kind = 'prints_wait' then
    select jsonb_agg(to_jsonb(x)) into v from (select * from public.print_jobs where printed_at is null and created_at >= now() - interval '6 hours' order by created_at limit 30) x;
  elsif p_kind = 'cancels' then
    select jsonb_agg(to_jsonb(x)) into v from (select * from public.cancel_requests
      where created_at >= now() - make_interval(days => coalesce(p_arg, '2')::int) or status = 'pending' or (status = 'rejected' and followup is null)
      order by created_at desc limit 200) x;
  else raise exception 'bad kind'; end if;
  return (with s as (select r->>'id' i, left(md5(r::text), 12) h, r from jsonb_array_elements(coalesce(v, '[]'::jsonb)) r)
    select jsonb_build_object(
      'c', coalesce((select jsonb_agg(jsonb_build_object('i', i, 'h', h, 'r', r)) from s where k->>i is distinct from h), '[]'::jsonb),
      'g', coalesce((select jsonb_agg(kk) from jsonb_object_keys(k) kk where not exists (select 1 from s where s.i = kk)), '[]'::jsonb)));
end $$;
revoke all on function public.admin_delta(text, text, jsonb) from public, anon;
grant execute on function public.admin_delta(text, text, jsonb) to authenticated;
