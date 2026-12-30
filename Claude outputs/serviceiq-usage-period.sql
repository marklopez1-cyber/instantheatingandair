-- ServiceIQ: usage for an exact billing period (from → to), so AppDepot Billing can charge AI
-- receptionist overage and extra users on each subscription renewal invoice. Included minutes scale
-- with the period length (e.g. an annual plan gets 12 months of minutes).
create or replace function public._ai_usage_period(p_company uuid, p_from timestamptz, p_to timestamptz)
returns jsonb language sql stable security definer set search_path to 'public' as $$
  with z as (
    select coalesce(nullif(c.settings->>'plan', ''), 'legacy') as plan from companies c where c.id = p_company
  ), u as (
    select count(*) filter (where coalesce(seconds, 0) > 0) as calls,
           coalesce(sum(ceil(coalesce(seconds, 0) / 60.0)), 0)::int as minutes
      from ai_usage where company_id = p_company and started_at >= p_from and started_at < p_to
  ), m as (
    select greatest(1, round(extract(epoch from (p_to - p_from)) / 86400.0 / 30.44))::int as months
  )
  select jsonb_build_object(
    'from', p_from, 'to', p_to, 'months', (select months from m),
    'plan', (select plan from z),
    'calls', (select calls from u),
    'minutes', (select minutes from u),
    'included', coalesce(p.ai_minutes, 0) * (select months from m),
    'overage_minutes', greatest((select minutes from u) - coalesce(p.ai_minutes, 0) * (select months from m), 0),
    'overage_rate', coalesce(p.ai_overage_rate, 0.20),
    'overage_amount', round(greatest((select minutes from u) - coalesce(p.ai_minutes, 0) * (select months from m), 0) * coalesce(p.ai_overage_rate, 0.20), 2),
    'users', (select count(*) from profiles pr where pr.company_id = p_company and coalesce(pr.active, true)),
    'max_users', p.max_users,
    'extra_user_price', p.extra_user_price
  ) from plans p where p.key = (select plan from z);
$$;
revoke execute on function public._ai_usage_period(uuid, timestamptz, timestamptz) from public, anon, authenticated;
