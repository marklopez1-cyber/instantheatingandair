-- ServiceIQ: let tenant admins manage their preset discounts (Senior, Military, First Responder, …)
-- in Business Setup. Stored where estimates, jobs and Instant Quote already read them:
-- companies.settings.discounts = [{ id, label, type: 'pct' | 'flat', value }]
create or replace function public.set_company_discounts(p_discounts jsonb)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare v jsonb;
begin
  if not public.is_admin() then raise exception 'Only admins can change this setting'; end if;
  if p_discounts is null or jsonb_typeof(p_discounts) <> 'array' then raise exception 'Discounts must be a list'; end if;
  if jsonb_array_length(p_discounts) > 30 then raise exception 'Up to 30 preset discounts'; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', coalesce(nullif(btrim(d->>'id'), ''), lower(regexp_replace(btrim(d->>'label'), '[^a-zA-Z0-9]+', '_', 'g'))),
           'label', left(btrim(d->>'label'), 60),
           'type', case when d->>'type' = 'flat' then 'flat' else 'pct' end,
           'value', round(least(greatest((d->>'value')::numeric, 0), case when d->>'type' = 'flat' then 100000 else 100 end), 2)
         )), '[]'::jsonb)
    into v
    from jsonb_array_elements(p_discounts) d
   where coalesce(btrim(d->>'label'), '') <> '' and coalesce((d->>'value')::numeric, 0) > 0;
  update public.companies set settings = coalesce(settings, '{}'::jsonb) || jsonb_build_object('discounts', v)
   where id = public.my_company();
  return v;
end $$;
revoke execute on function public.set_company_discounts(jsonb) from anon;
grant execute on function public.set_company_discounts(jsonb) to authenticated;
