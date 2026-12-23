-- 🍗 Chicken Coupon (owner 12/23): ₱50 off when the order has 1 whole chicken or 2 halves (half & half), any flavor, bone-in or boneless.
-- discount_type = 'chicken' : flat amount, only with a chicken set in the order · one chicken coupon per order · each printed code works once.
alter table public.coupon_codes drop constraint coupon_codes_discount_type_check;
alter table public.coupon_codes add constraint coupon_codes_discount_type_check check (discount_type in ('amount','percent','item','chicken'));
alter table public.member_coupons drop constraint member_coupons_discount_type_check;
alter table public.member_coupons add constraint member_coupons_discount_type_check check (discount_type in ('amount','percent','item','chicken'));

-- whole = 2 halves; paid lines only (same rule as hasChickenSet in common.js)
create or replace function public.order_has_chicken_set(p_items jsonb) returns boolean
language sql immutable set search_path to 'public' as $$
  select coalesce(sum((case when exists (select 1 from jsonb_array_elements(case when jsonb_typeof(e->'opts') = 'array' then e->'opts' else '[]'::jsonb end) o
                                          where o->>'ko' = '한마리' or o->>'en' = 'Whole') then 2 else 1 end) * coalesce((e->>'qty')::numeric, 0)), 0) >= 2
    from jsonb_array_elements(p_items) e
   where e->>'id' ~ '^(chicken_(bone|boneless|boneless_fried)|(fried|yangnyeom|garlic|soy|spicysoy)_(bone|boneless))$'
     and coalesce((e->>'unitPrice')::numeric, 0) > 0
$$;

do $mig$
declare d text := pg_get_functiondef('public.place_order(jsonb)'::regprocedure); a text; b text;
begin
  if position('coupon_chicken_only' in d) > 0 then return; end if;
  a := 'if v_sub < c.min_order then raise exception ''coupon_min_order:%'', c.min_order; end if;';
  b := a || E'\n      if c.discount_type = ''chicken'' then\n        if not public.order_has_chicken_set(p->''items'') then raise exception ''coupon_chicken_only''; end if;\n        if (select count(*) from public.member_coupons x where x.id = any(v_cids) and x.discount_type = ''chicken'') > 1 then raise exception ''coupon_stack_not_allowed''; end if;\n      end if;';
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 'anchor 1'; end if;
  d := replace(d, a, b);
  a := 'if v_sub < coalesce(vk.min_order, 0) then raise exception ''coupon_min_order:%'', vk.min_order; end if;';
  b := a || E'\n    if vk.discount_type = ''chicken'' and not public.order_has_chicken_set(p->''items'') then raise exception ''coupon_chicken_only''; end if;';
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 'anchor 2'; end if;
  execute replace(d, a, b);
end $mig$;
