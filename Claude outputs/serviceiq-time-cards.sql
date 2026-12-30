-- ServiceIQ: Time Cards & Payroll. Paste into Supabase SQL Editor and Run.

-- Add-on (Platform admin → tenant → Add-ons → "Time Cards & Payroll")
insert into public.addons (key, name, description, features, prices, sort)
select 'time_cards', 'Time Cards & Payroll', 'Clock in/out and job timers with GPS, timesheets, pay runs, and labor expenses in Bookkeeping.', array['time_cards'], '{}'::jsonb, 40
where not exists (select 1 from public.addons where key = 'time_cards');

-- Pay-period settings (per tenant)
alter table public.company_invoice_settings
  add column if not exists pay_cycle text default 'biweekly',       -- weekly | biweekly | every_n_weeks | semimonthly | monthly
  add column if not exists pay_cycle_weeks integer default 2,
  add column if not exists pay_cycle_anchor date,                   -- first day of any pay period (weekly-based cycles)
  add column if not exists workweek_start integer default 0;        -- 0 = Sunday … 6 = Saturday (overtime week)

-- How each person is paid
create table if not exists public.worker_pay_profiles (
  profile_id uuid primary key references public.profiles(id) on delete cascade,
  company_id uuid not null default public.my_company() references public.companies(id) on delete cascade,
  worker_type text not null default 'w2' check (worker_type in ('w2','1099')),
  hourly_rate numeric not null default 0,
  overtime_eligible boolean not null default true,
  include_commission boolean not null default true,
  pay_method text not null default 'check' check (pay_method in ('check','zelle','cash','ach','payroll_provider')),
  zelle_handle text,
  updated_at timestamptz not null default now()
);
alter table public.worker_pay_profiles enable row level security;
drop policy if exists "pay profiles admin" on public.worker_pay_profiles;
create policy "pay profiles admin" on public.worker_pay_profiles for all
  using (company_id = public.my_company() and public.is_admin())
  with check (company_id = public.my_company() and public.is_admin());
drop policy if exists "pay profiles own" on public.worker_pay_profiles;
create policy "pay profiles own" on public.worker_pay_profiles for select using (profile_id = auth.uid());

-- Time entries: shift (clock in/out), break (unpaid, inside a shift), job (timer on a job)
create table if not exists public.time_entries (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null default public.my_company() references public.companies(id) on delete cascade,
  profile_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null check (kind in ('shift','break','job')),
  job_id uuid references public.jobs(id) on delete set null,
  started_at timestamptz not null,
  ended_at timestamptz,
  start_lat double precision, start_lng double precision, start_address text,
  end_lat double precision, end_lng double precision, end_address text,
  source text not null default 'app',
  note text,
  edited_by uuid, edited_at timestamptz, edit_reason text,
  created_at timestamptz not null default now(),
  check (ended_at is null or ended_at >= started_at)
);
create index if not exists time_entries_company_profile_started on public.time_entries (company_id, profile_id, started_at);
create index if not exists time_entries_open on public.time_entries (profile_id) where ended_at is null;
alter table public.time_entries enable row level security;
drop policy if exists "time entries read" on public.time_entries;
create policy "time entries read" on public.time_entries for select
  using (company_id = public.my_company() and (public.is_admin() or profile_id = auth.uid()));
drop policy if exists "time entries admin write" on public.time_entries;
create policy "time entries admin write" on public.time_entries for all
  using (company_id = public.my_company() and public.is_admin())
  with check (company_id = public.my_company() and public.is_admin());

-- Pay runs
create table if not exists public.pay_runs (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null default public.my_company() references public.companies(id) on delete cascade,
  period_start date not null,
  period_end date not null,
  status text not null default 'draft' check (status in ('draft','approved','paid','void')),
  notes text,
  created_by uuid, created_at timestamptz not null default now(),
  approved_by uuid, approved_at timestamptz,
  paid_at timestamptz
);
create index if not exists pay_runs_company_period on public.pay_runs (company_id, period_start desc);
alter table public.pay_runs enable row level security;
drop policy if exists "pay runs admin" on public.pay_runs;
create policy "pay runs admin" on public.pay_runs for all
  using (company_id = public.my_company() and public.is_admin())
  with check (company_id = public.my_company() and public.is_admin());

create table if not exists public.pay_run_lines (
  id uuid primary key default gen_random_uuid(),
  pay_run_id uuid not null references public.pay_runs(id) on delete cascade,
  company_id uuid not null default public.my_company() references public.companies(id) on delete cascade,
  profile_id uuid references public.profiles(id) on delete set null,
  worker_name text, worker_type text,
  hourly_rate numeric default 0,
  regular_hours numeric default 0, overtime_hours numeric default 0,
  regular_pay numeric default 0, overtime_pay numeric default 0,
  commission numeric default 0, tips numeric default 0,
  adjustment numeric default 0, adjustment_note text,
  gross numeric default 0,
  paid_amount numeric, method text, reference text, paid_on date,
  expense_txn_id uuid,
  created_at timestamptz not null default now()
);
create index if not exists pay_run_lines_run on public.pay_run_lines (pay_run_id);
alter table public.pay_run_lines enable row level security;
drop policy if exists "pay run lines admin" on public.pay_run_lines;
create policy "pay run lines admin" on public.pay_run_lines for all
  using (company_id = public.my_company() and public.is_admin())
  with check (company_id = public.my_company() and public.is_admin());
drop policy if exists "pay run lines own" on public.pay_run_lines;
create policy "pay run lines own" on public.pay_run_lines for select
  using (profile_id = auth.uid() and exists (select 1 from public.pay_runs r where r.id = pay_run_id and r.status in ('approved','paid')));

-- Commission + tips earned in a date range (admin only), per tech name / id.
create or replace function public.payroll_commission(p_start timestamptz, p_end timestamptz)
returns table(tech_name text, technician_id uuid, commission numeric, tips numeric)
language plpgsql stable security definer set search_path = public as $$
declare v uuid := public.my_company();
begin
  if not public.is_admin() then raise exception 'not authorized'; end if;
  return query
  with c as (
    select lower(r.tech_name) as n, sum(r.share) as s from public._commission_rows(v, p_start) r
    where r.paid_at >= p_start and r.paid_at < p_end group by 1
  ), t as (
    select lower(coalesce(jt.technician_name, '')) as n, max(jt.technician_id::text)::uuid as tid, sum(jt.tech_share) as s
    from public.job_tips jt where jt.company_id = v and jt.created_at >= p_start and jt.created_at < p_end group by 1
  )
  select coalesce(c.n, t.n), t.tid, coalesce(c.s, 0)::numeric, coalesce(t.s, 0)::numeric
  from c full join t on t.n = c.n;
end $$;
