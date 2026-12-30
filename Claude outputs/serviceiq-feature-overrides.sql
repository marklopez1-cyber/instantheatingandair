-- ServiceIQ: let the platform admin's add-on switch turn a feature OFF even when the tenant's plan
-- includes it (e.g. Truck Inventory on Business). Operator choices are kept separately from billing,
-- so a billing sync never undoes them.
create table if not exists public.company_feature_overrides (
  company_id uuid not null references public.companies(id) on delete cascade,
  feature text not null,
  enabled boolean not null,
  updated_at timestamptz not null default now(),
  primary key (company_id, feature)
);
alter table public.company_feature_overrides enable row level security;
drop policy if exists "feature overrides operator" on public.company_feature_overrides;
create policy "feature overrides operator" on public.company_feature_overrides for all
  using (public.is_platform_admin()) with check (public.is_platform_admin());

-- Features = (plan + active add-ons) minus anything the operator turned off.
create or replace function public.company_features(p_company uuid)
returns text[] language sql stable security definer set search_path to 'public' as $function$
  select coalesce(array_agg(distinct f), '{}'::text[]) from unnest(
      coalesce((select p.features from public.plans p
          where p.key = coalesce(nullif((select settings->>'plan' from public.companies where id = p_company), ''), 'legacy')), '{}'::text[])
      || coalesce((select array_agg(distinct af)
          from public.company_addons ca join public.addons a on a.key = ca.addon_key, unnest(a.features) af
          where ca.company_id = p_company and ca.active), '{}'::text[])
    ) f
   where not exists (select 1 from public.company_feature_overrides o
                      where o.company_id = p_company and o.feature = f and o.enabled = false);
$function$;

-- Platform admin add-on switch: Off also blocks the feature if the plan includes it; On lifts that block.
create or replace function public.platform_set_addon(p_company uuid, p_addon text, p_active boolean)
returns void language plpgsql security definer set search_path to 'public' as $function$
declare v_feats text[];
begin
  if not public.is_platform_admin() then raise exception 'not authorized'; end if;
  insert into public.company_addons(company_id, addon_key, active) values (p_company, p_addon, p_active)
    on conflict (company_id, addon_key) do update set active = excluded.active;
  select features into v_feats from public.addons where key = p_addon;
  if p_active then
    delete from public.company_feature_overrides where company_id = p_company and feature = any(coalesce(v_feats, '{}')) and enabled = false;
  else
    insert into public.company_feature_overrides (company_id, feature, enabled)
      select p_company, f, false from unnest(coalesce(v_feats, '{}')) f
      on conflict (company_id, feature) do update set enabled = false, updated_at = now();
  end if;
end; $function$;

-- Admin tenant screen: show each add-on's real on/off state and whether the plan includes it.
do $$
declare d text;
begin
  d := pg_get_functiondef('public.platform_tenant_detail'::regproc);
  if position('''included''' in d) = 0 then
    d := replace(d, $q$'key', a.key, 'name', a.name, 'active', coalesce(ca.active,false),$q$,
      $q$'key', a.key, 'name', a.name, 'active', (a.features <@ public.company_features(p_company)),
        'included', (a.features <@ coalesce((select p.features from public.plans p where p.key = coalesce(nullif((select settings->>'plan' from public.companies where id = p_company), ''), 'legacy')), '{}'::text[])),$q$);
    execute d;
  end if;
end $$;

-- Instant Heating and Air: honor the Truck Inventory "off" you already set.
insert into public.company_feature_overrides (company_id, feature, enabled)
select ca.company_id, f, false
  from public.company_addons ca join public.addons a on a.key = ca.addon_key, unnest(a.features) f
 where ca.addon_key = 'truck_inventory' and ca.active = false
on conflict (company_id, feature) do update set enabled = false, updated_at = now();
