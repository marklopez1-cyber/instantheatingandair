-- ServiceIQ: fixed per-job pay for 1099 contractors, set on line items. ADMIN-ONLY — stored in their
-- own tables that technicians/contractors and customers can't read.

-- 1) Default contractor pay per price-book item.
create table if not exists public.catalog_contractor_costs (
  catalog_id uuid primary key references public.service_catalog(id) on delete cascade,
  company_id uuid not null default public.my_company() references public.companies(id) on delete cascade,
  amount numeric(12,2) not null check (amount >= 0),
  updated_at timestamptz not null default now()
);
alter table public.catalog_contractor_costs enable row level security;
drop policy if exists "contractor costs admin" on public.catalog_contractor_costs;
create policy "contractor costs admin" on public.catalog_contractor_costs for all
  using (company_id = public.my_company() and public.is_admin())
  with check (company_id = public.my_company() and public.is_admin());

-- 2) Contractor pay on a job's line item. paid_to null = the job's (first) assigned person.
create table if not exists public.job_line_costs (
  service_line_id uuid primary key references public.service_lines(id) on delete cascade,
  company_id uuid not null default public.my_company() references public.companies(id) on delete cascade,
  job_id uuid not null references public.jobs(id) on delete cascade,
  amount numeric(12,2) not null default 0 check (amount >= 0),
  paid_to uuid references public.profiles(id) on delete set null,
  auto boolean not null default false,          -- filled from the price-book default (not typed by an admin)
  updated_at timestamptz not null default now()
);
create index if not exists job_line_costs_job on public.job_line_costs(job_id);
alter table public.job_line_costs enable row level security;
drop policy if exists "job line costs admin" on public.job_line_costs;
create policy "job line costs admin" on public.job_line_costs for all
  using (company_id = public.my_company() and public.is_admin())
  with check (company_id = public.my_company() and public.is_admin());

-- 3) Fill in the price-book default when a job line is added (or renamed to a different item).
create or replace function public.job_line_cost_autofill()
returns trigger language plpgsql security definer set search_path to 'public' as $$
declare v_amt numeric; v_row public.job_line_costs%rowtype;
begin
  if new.parent_type <> 'job' then return new; end if;
  if tg_op = 'UPDATE' and lower(btrim(coalesce(new.name, ''))) = lower(btrim(coalesce(old.name, ''))) then return new; end if;
  select cc.amount into v_amt
    from public.service_catalog sc join public.catalog_contractor_costs cc on cc.catalog_id = sc.id
   where sc.company_id = new.company_id and lower(btrim(sc.name)) = lower(btrim(coalesce(new.name, '')))
   order by sc.active desc limit 1;
  select * into v_row from public.job_line_costs where service_line_id = new.id;
  if found and not v_row.auto then return new; end if;     -- an admin set it by hand: leave it
  if v_amt is null then
    if found then delete from public.job_line_costs where service_line_id = new.id; end if;
  else
    insert into public.job_line_costs (service_line_id, company_id, job_id, amount, auto)
    values (new.id, new.company_id, new.parent_id, v_amt, true)
    on conflict (service_line_id) do update set amount = excluded.amount, updated_at = now();
  end if;
  return new;
end $$;
drop trigger if exists trg_job_line_cost_autofill on public.service_lines;
create trigger trg_job_line_cost_autofill after insert or update of name on public.service_lines
  for each row execute function public.job_line_cost_autofill();

-- 4) Who gets each job's contractor pay (1099 contractors only).
create or replace function public._job_contractor_pay(p_company uuid)
returns table(job_id uuid, payee uuid, amount numeric)
language sql stable security definer set search_path to 'public' as $$
  with base as (
    select c.job_id,
           coalesce(c.paid_to, (select ap.profile_id from public._assigned_profile(p_company, btrim(split_part(coalesce(j.assigned, ''), ',', 1))) ap)) as payee,
           c.amount
      from public.job_line_costs c join public.jobs j on j.id = c.job_id
     where c.company_id = p_company and c.amount > 0
  )
  select b.job_id, b.payee, sum(b.amount)::numeric
    from base b
   where exists (select 1 from public.worker_pay_profiles w
                  where w.company_id = p_company and w.worker_type = '1099' and w.profile_id = b.payee)
   group by b.job_id, b.payee;
$$;
revoke execute on function public._job_contractor_pay(uuid) from public, anon, authenticated;

-- 5) Pay runs: per-job pay earned in a period (jobs completed in the period).
create or replace function public.payroll_per_job_pay(p_start timestamptz, p_end timestamptz)
returns table(profile_id uuid, amount numeric, job_ids uuid[])
language plpgsql stable security definer set search_path to 'public' as $$
declare v uuid := public.my_company();
begin
  if not public.is_admin() then raise exception 'not authorized'; end if;
  return query
    select x.payee, sum(x.amount)::numeric, array_agg(x.job_id)
      from public._job_contractor_pay(v) x join public.jobs j on j.id = x.job_id
     where x.payee is not null and j.completed_at >= p_start and j.completed_at < p_end
       and coalesce(j.status, '') not ilike '%cancel%'
     group by x.payee;
end $$;
revoke execute on function public.payroll_per_job_pay(timestamptz, timestamptz) from anon;
grant execute on function public.payroll_per_job_pay(timestamptz, timestamptz) to authenticated;

alter table public.pay_run_lines add column if not exists per_job_pay numeric(12,2) not null default 0;

-- 6) No double pay: no commission for a contractor on a job where they get fixed per-job pay.
do $$
declare d text;
begin
  d := pg_get_functiondef('public._commission_rows'::regproc);
  if position('_job_contractor_pay' in d) = 0 then
    d := replace(d, $q$and coalesce(rp.commission_enabled, true) = true;$q$,
      $q$and coalesce(rp.commission_enabled, true) = true
    and not exists (select 1 from public._job_contractor_pay(p_company) cp where cp.job_id = s.job_id and cp.payee = rp.profile_id);$q$);
    execute d;
  end if;
end $$;
