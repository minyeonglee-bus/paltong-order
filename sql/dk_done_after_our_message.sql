-- 배달K 완료(6) 버튼은 우리 "배달이 도착했습니다" 안내가 배달K 채팅에 나간 뒤에 누름 (사장님 12/20) — DB에 적용한 전체 함수
CREATE OR REPLACE FUNCTION public.dk_status_report(p_key text, p_list jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_key text; it jsonb; v_dk text; v_lv int; v_gone boolean; v_pick boolean; s public.dk_order_sync; o public.orders;
  v_prev int; todo jsonb := '[]'::jsonb; v_target int;
begin
  select key into v_key from public.dk_inbox_cfg where id = 1;
  if v_key is null or p_key is distinct from v_key then raise exception 'bad_key'; end if;
  update public.dk_inbox_cfg set last_seen = now() where id = 1;

  for it in select * from jsonb_array_elements(coalesce(p_list, '[]'::jsonb)) loop
    v_dk := nullif(trim(it->>'dk'), ''); continue when v_dk is null;
    v_lv := nullif(it->>'level', '')::int; v_gone := coalesce((it->>'gone')::boolean, false); v_pick := coalesce((it->>'pickup')::boolean, false);
    select * into s from public.dk_order_sync where dk_id = v_dk;
    v_prev := s.dk_level;
    o := public.dk_find_order(v_dk);
    v_pick := v_pick or coalesce(o.order_type, '') = 'pickup';
    insert into public.dk_order_sync(dk_id, order_id, pickup, dk_level, dk_label, dk_gone, dk_seen_at, updated_at)
    values (v_dk, o.id, v_pick, case when v_gone then v_prev else v_lv end, nullif(it->>'label', ''), v_gone, now(), now())
    on conflict (dk_id) do update set order_id = coalesce(excluded.order_id, dk_order_sync.order_id), pickup = excluded.pickup or dk_order_sync.pickup,
      dk_level = case when v_gone then dk_order_sync.dk_level else coalesce(excluded.dk_level, dk_order_sync.dk_level) end,
      dk_label = coalesce(excluded.dk_label, dk_order_sync.dk_label), dk_gone = v_gone, dk_seen_at = now(), updated_at = now()
    returning * into s;
    continue when o.id is null;

    -- 2026-11-29: an order that disappears from DK after level 4 (배달시작/픽업 단계) or later is finished, not cancelled,
    -- for pickup and delivery alike. (Previously pickup used level 5, which raised a false cancel alert for DK-12.)
    if not v_gone and v_lv = -1 or (v_gone and coalesce(s.dk_level, 0) < 4) then
      if o.status not in ('done', 'cancelled') and coalesce(s.alerted, '') not like '%cancel%' then
        begin perform public.push_send('⚠️ 배달K 주문 취소?' || ' #' || v_dk,
          'DK-' || o.order_no || ' — 배달K에서 ' || case when v_gone then '주문이 사라졌어요' else '취소됐어요' end || '. 확인 후 우리 앱에서도 취소하세요 · Check & cancel in the app', 'dkc-' || v_dk, 'order');
        exception when others then null; end;
        update public.dk_order_sync set alerted = coalesce(alerted, '') || ' cancel' where dk_id = v_dk;
      end if;
    elsif (not v_gone and v_lv = 6) or (v_gone and coalesce(s.dk_level, 0) >= 4) then
      if o.status in ('confirmed', 'delivering', 'accepted') and o.rider_id is null then
        update public.orders set status = 'done', delivered_at = coalesce(delivered_at, now()), updated_at = now() where id = o.id;
      end if;
    elsif not v_gone and v_lv = 3 and o.status = 'accepted' then
      update public.orders set status = 'confirmed', confirmed_at = coalesce(confirmed_at, now()), updated_at = now() where id = o.id;
    elsif not v_gone and v_lv = 5 and not s.pickup and o.status = 'delivering' and o.rider_id is null then
      update public.orders set arrived_at = coalesce(arrived_at, now()), updated_at = now() where id = o.id and arrived_at is null;
    elsif not v_gone and v_lv in (4, 5) and not s.pickup then
      if o.status in ('confirmed', 'accepted') and o.rider_id is null then
        update public.orders set status = 'delivering', picked_up_at = coalesce(picked_up_at, now()), updated_at = now() where id = o.id;
      end if;
    end if;

    if not v_gone and v_lv between 1 and 5 then
      select * into o from public.orders where id = o.id;
      v_target := case when o.status = 'done' then 6 when o.status = 'delivering' and not s.pickup and o.arrived_at is not null then 5 when o.status = 'delivering' and not s.pickup then 4
                       when o.status = 'confirmed' then 3 when o.status = 'accepted' then 2 else null end;
      if v_target is not null and v_target > v_lv
         and (s.push_error is null or s.push_tried_at < now() - interval '10 minutes')
         -- 완료(6)는 우리 도착 안내가 배달K 채팅에 먼저 나간 뒤에 누름 → 순서: 우리 "배달이 도착했습니다" → 배달K "배달이 완료 되었습니다" (사장님 12/20). 3분 넘게 안 나가면 그냥 진행
         and not (v_target = 6 and exists (select 1 from public.dk_outbox b where b.order_id = o.id and b.sent_at is null and b.created_at > now() - interval '3 minutes')) then
        todo := todo || jsonb_build_object('dk', v_dk, 'target', v_target, 'order_no', o.order_no);
      end if;
    end if;
  end loop;
  return jsonb_build_object('ok', true, 'todo', todo);
end $function$
;
