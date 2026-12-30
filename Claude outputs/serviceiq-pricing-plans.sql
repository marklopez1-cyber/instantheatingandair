-- ServiceIQ: new plans (Starter $89 / Pro $229 / Business $449) + AI receptionist minute metering.
--   • Each plan turns on its features automatically (company_features = plan features + add-ons).
--   • Companies with no plan set yet keep everything they could use before ("legacy"), and existing
--     add-ons keep working, so no current customer loses a feature.
--   • AI receptionist minutes are recorded per call; Pro includes 200/mo, Business 600/mo, extra
--     minutes $0.20. Billing pulls monthly usage from /api/billing/usage.

-- 1) Plans
alter table public.plans add column if not exists ai_minutes integer not null default 0;
alter table public.plans add column if not exists max_users integer;
alter table public.plans add column if not exists extra_user_price numeric(8,2);
alter table public.plans add column if not exists ai_overage_rate numeric(8,4) not null default 0.20;
alter table public.plans add column if not exists annual_monthly_price numeric(8,2);

insert into public.plans (key, name, monthly_price, features, sort) values
  ('starter', 'Starter', 89, '{}', 1), ('pro', 'Pro', 229, '{}', 2), ('business', 'Business', 449, '{}', 3), ('legacy', 'Legacy', 0, '{}', 99)
on conflict (key) do nothing;

update public.plans set monthly_price = 89, annual_monthly_price = 75, max_users = 3, extra_user_price = null, ai_minutes = 0,
  features = array['crm','scheduling','invoicing','online_booking','estimates','time_cards']
 where key = 'starter';
update public.plans set monthly_price = 229, annual_monthly_price = 195, max_users = 8, extra_user_price = 29, ai_minutes = 200,
  features = array['crm','scheduling','invoicing','online_booking','estimates','time_cards',
                   'phone','voicemail','call_routing','ai_receptionist','payroll','service_plans']
 where key = 'pro';
update public.plans set monthly_price = 449, annual_monthly_price = 379, max_users = 20, extra_user_price = 25, ai_minutes = 600,
  features = array['crm','scheduling','invoicing','online_booking','estimates','time_cards',
                   'phone','voicemail','call_routing','ai_receptionist','payroll','service_plans',
                   'truck_inventory','instant_quote_ai','bookkeeping','commission_splits','call_recording',
                   'multi_location','advanced_reporting']
 where key = 'business';
-- No plan set yet: everything that was available without an add-on before this change.
update public.plans set monthly_price = 0, max_users = null, ai_minutes = 200,
  features = array['crm','scheduling','invoicing','online_booking','phone','voicemail','call_routing',
                   'ai_receptionist','payroll','bookkeeping','commission_splits','call_recording']
 where key = 'legacy';

create or replace function public.company_features(p_company uuid)
returns text[] language sql stable security definer set search_path to 'public' as $function$
  select coalesce((select p.features from public.plans p
      where p.key = coalesce(nullif((select settings->>'plan' from public.companies where id = p_company), ''), 'legacy')), '{}'::text[])
    || coalesce((select array_agg(distinct f)
      from public.company_addons ca join public.addons a on a.key = ca.addon_key, unnest(a.features) f
      where ca.company_id = p_company and ca.active), '{}'::text[]);
$function$;

-- 2) Add-ons: Instant Quote AI stays a paid add-on on Starter/Pro (included in Business). Estimates
--    and inventory are now plan features; their add-on rows stay so existing subscribers keep access.
--    The Time Cards add-on keeps including pay runs for companies that already have it.
update public.addons set prices = '{"starter": 99, "pro": 99}'::jsonb where key = 'instant_quote_ai';
update public.addons set prices = '{}'::jsonb where key in ('estimates', 'truck_inventory');
update public.addons set features = array['time_cards', 'payroll'] where key = 'time_cards';

-- 3) AI receptionist usage (one row per AI-answered call)
create table if not exists public.ai_usage (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  call_sid text not null unique,
  started_at timestamptz not null default now(),
  ended_at timestamptz,
  seconds integer check (seconds >= 0 and seconds <= 14400)
);
create index if not exists ai_usage_company_started on public.ai_usage(company_id, started_at);
alter table public.ai_usage enable row level security;
drop policy if exists "ai usage admin read" on public.ai_usage;
create policy "ai usage admin read" on public.ai_usage for select
  using (company_id = public.my_company() and public.is_admin());

-- Usage for a company and calendar month (company time zone). Each call rounds up to a whole minute.
create or replace function public._ai_usage_month(p_company uuid, p_month date default null)
returns jsonb language sql stable security definer set search_path to 'public' as $$
  with z as (
    select coalesce(nullif(trim(c.settings->>'timezone'), ''), 'America/Phoenix') as tz,
           coalesce(nullif(c.settings->>'plan', ''), 'legacy') as plan
      from companies c where c.id = p_company
  ), m as (
    select date_trunc('month', coalesce(p_month, (now() at time zone (select tz from z))::date))::date as d
  ), b as (
    select ((select d from m)::timestamp at time zone (select tz from z)) as s,
           (((select d from m) + interval '1 month')::timestamp at time zone (select tz from z)) as e
  ), u as (
    select count(*) filter (where coalesce(seconds, 0) > 0) as calls,
           coalesce(sum(ceil(coalesce(seconds, 0) / 60.0)), 0)::int as minutes
      from ai_usage, b where company_id = p_company and started_at >= b.s and started_at < b.e
  )
  select jsonb_build_object(
    'month', to_char((select d from m), 'YYYY-MM'),
    'resets_on', to_char((select d from m) + interval '1 month', 'YYYY-MM-DD'),
    'plan', (select plan from z),
    'calls', (select calls from u),
    'minutes', (select minutes from u),
    'included', coalesce(p.ai_minutes, 0),
    'overage_minutes', greatest((select minutes from u) - coalesce(p.ai_minutes, 0), 0),
    'overage_rate', coalesce(p.ai_overage_rate, 0.20),
    'overage_amount', round(greatest((select minutes from u) - coalesce(p.ai_minutes, 0), 0) * coalesce(p.ai_overage_rate, 0.20), 2),
    'users', (select count(*) from profiles pr where pr.company_id = p_company and coalesce(pr.active, true)),
    'max_users', p.max_users,
    'extra_user_price', p.extra_user_price
  ) from plans p where p.key = (select plan from z);
$$;
revoke execute on function public._ai_usage_month(uuid, date) from public, anon, authenticated;

-- Admin view of their own company's usage (Business Setup card).
create or replace function public.ai_usage_summary(p_month date default null)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
begin
  if not public.is_admin() then raise exception 'not authorized'; end if;
  return public._ai_usage_month(public.my_company(), p_month);
end $$;
grant execute on function public.ai_usage_summary(date) to authenticated;
