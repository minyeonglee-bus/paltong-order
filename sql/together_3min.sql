-- ⏱ 같이 배송 질문에 3분 안에 답이 없으면 포스 잠금 자동 해제 + 직원 알림 (사장님 1/1). 문구: "3분 이내로 답변이 없으시면 더 빠른 방법으로 보내드릴게요"
alter table public.orders add column if not exists together_timeout_at timestamptz;

do $m$
declare d text; n text;
begin
  d := pg_get_functiondef('public.cook_done_msg(public.orders,timestamptz)'::regprocedure);
  if position('3분 이내' in d) = 0 then
    n := replace(d, '"아니요"라고 답해 주세요 🙏', '"아니요"라고 답해 주세요.\n3분 이내로 답변이 없으시면 더 빠른 방법으로 보내드릴게요 🙏');
    n := replace(n, 'if you prefer an outside courier 🙏', 'if you prefer an outside courier.\nIf we do not hear from you within 3 minutes, we will send it the faster way 🙏');
    if position('3분 이내' in n) = 0 or position('within 3 minutes' in n) = 0 then raise exception 'msg edit failed'; end if;
    execute n;
  end if;
  d := pg_get_functiondef('public.orders_together_wait()'::regprocedure);
  if position('3 minutes' in d) = 0 then
    n := replace(d, 'old.together_asked_at is not null and', 'old.together_asked_at > now() - interval ''3 minutes'' and');
    if n = d then raise exception 'wait edit failed'; end if;
    execute n;
  end if;
end $m$;

create or replace function public.together_timeout_run() returns int
language plpgsql security definer set search_path = public as $$
declare o record; n int := 0;
begin
  for o in update public.orders set together_timeout_at = now(), updated_at = now()
            where status = 'confirmed' and together_ok is null and together_timeout_at is null and rider_id is null and not coalesce(staff_delivery, false)
              and together_asked_at between now() - interval '2 hours' and now() - interval '3 minutes'
            returning id, order_prefix || '-' || order_no code
  loop
    n := n + 1;
    begin perform public.push_send('⏱ 3분 답 없음 · ' || o.code, '더 빠른 방법으로 바로 보내세요 · No reply in 3 min, send it the faster way now', 'tgt-' || o.id, 'msg');
    exception when others then null; end;
  end loop;
  return n;
end $$;
revoke execute on function public.together_timeout_run() from public, anon, authenticated;
select cron.schedule('paltong-together-timeout', '* * * * *', 'select public.together_timeout_run()');
