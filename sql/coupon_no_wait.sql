-- 🎟 사과 쿠폰 30분 대기 면제 (사장님 2026-12-25) — 적용 완료 (migration: coupon_no_wait_sorry_20261225)
-- coupon_codes.no_wait = true 인 번호만 "처음 접속한 기기 30분 대기"(device_too_new)를 건너뜀.
-- 시크릿 모드·1회 사용·차단 규칙은 그대로. coupon_guard_v2.sql 다음에 실행.
alter table public.coupon_codes add column if not exists no_wait boolean not null default false;
do $m$
declare d text; a text := 'elsif v_dev is null or seen is null or seen > now() - interval ''30 minutes'' then why := ''device_too_new'';';
  b text := 'elsif v_dev is null or ((seen is null or seen > now() - interval ''30 minutes'') and not exists (select 1 from public.coupon_codes k where k.code = c and k.no_wait)) then why := ''device_too_new'';';
begin
  d := pg_get_functiondef('public.coupon_guard(text,text,text,text,text,boolean)'::regprocedure);
  if position(b in d) > 0 then return; end if;
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'patch target not found once'; end if;
  execute replace(d, a, b);
end $m$;
-- 번호 지정은 DB에서만 (쿠폰번호는 저장소에 적지 않음):
--   update public.coupon_codes set no_wait = true where code in (...);
