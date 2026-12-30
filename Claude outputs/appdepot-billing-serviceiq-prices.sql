-- AppDepot Billing (Supabase project "appdepot-billing", NOT instant-quote):
-- new ServiceIQ prices and plan features. After running this, open Admin → Products → ServiceIQ and
-- click "Sync to Stripe" — that creates the new Stripe prices and archives the old ones. Current
-- subscribers keep the price they signed up at until you move them.

-- Plan features (shown on the billing pricing page / checkout)
update public.plans pl set features = v.features
  from public.products pr,
       (values
         ('starter',  array['Up to 3 users', 'CRM, scheduling & online booking', 'Estimates & invoicing', 'GPS time clock', 'iPhone & Android apps']),
         ('pro',      array['Up to 8 users, then $29/user', 'Everything in Starter', 'AI receptionist — 200 min/mo', 'Business phone & texting', 'Checklists & repair quotes', 'Team pay & pay runs', 'Reviews & memberships']),
         ('business', array['Up to 20 users, then $25/user', 'Everything in Pro', 'AI receptionist — 600 min/mo', 'Instant Quote AI included', 'Truck inventory & bookkeeping', 'Commission splits & 1099 pay', 'Multi-location & priority onboarding'])
       ) as v(slug, features)
 where pr.slug = 'serviceiq' and pl.product_id = pr.id and pl.slug = v.slug;

-- Prices in cents (annual = 12 × the annual monthly rate: $75, $195, $379)
update public.prices p set unit_amount_cents = v.cents
  from public.plans pl, public.products pr,
       (values ('starter','month',8900), ('starter','year',90000),
               ('pro','month',22900),    ('pro','year',234000),
               ('business','month',44900), ('business','year',454800)) as v(plan, intv, cents)
 where pr.slug = 'serviceiq' and pl.product_id = pr.id and pl.slug = v.plan
   and p.plan_id = pl.id and p.interval::text = v.intv;

-- Truck Inventory is now part of the Business plan — stop selling it on its own (anyone already
-- subscribed keeps it).
update public.products set is_active = false where slug = 'serviceiq-truck-inventory';

-- Check
select pl.slug, p.interval, p.unit_amount_cents / 100.0 as dollars
  from public.prices p join public.plans pl on pl.id = p.plan_id join public.products pr on pr.id = pl.product_id
 where pr.slug = 'serviceiq' order by pl.display_order, p.interval;
