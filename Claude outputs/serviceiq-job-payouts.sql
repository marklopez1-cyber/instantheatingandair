-- ServiceIQ: mark individual job payouts (a job's commission, or a 1099 contractor's per-job pay) as
-- paid. Each one is recorded in Bookkeeping, and pay runs skip anything already paid this way.

create table if not exists public.job_payouts (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null default public.my_company() references public.companies(id) on delete cascade,
  job_id uuid not null references public.jobs(id) on delete cascade,
  kind text not null check (kind in ('commission', 'per_job')),
  worker_key text not null,                 -- lower(technician name) — how commission rows identify people
  worker_name text,
  profile_id uuid references public.profiles(id) on delete set null,
  amount numeric(12,2) not null check (amount > 0),
  method text not null,
  reference text,
  paid_on date not null default current_date,
  expense_txn_id uuid,
  created_by uuid,
  created_at timestamptz not null default now(),
  unique (job_id, kind, worker_key)
);
create index if not exists job_payouts_job on public.job_payouts(job_id);
alter table public.job_payouts enable row level security;
drop policy if exists "job payouts admin" on public.job_payouts;
create policy "job payouts admin" on public.job_payouts for all
  using (company_id = public.my_company() and public.is_admin())
  with check (company_id = public.my_company() and public.is_admin());

-- Pay runs: leave out commission already paid job-by-job.
do $$
declare d text;
begin
  d := pg_get_functiondef('public.payroll_commission'::regproc);
  if position('job_payouts' in d) = 0 then
    d := replace(d, $q$where r.paid_at >= p_start and r.paid_at < p_end group by 1$q$,
      $q$where r.paid_at >= p_start and r.paid_at < p_end
      and not exists (select 1 from public.job_payouts jp where jp.job_id = r.job_id and jp.kind = 'commission' and jp.worker_key = lower(btrim(r.tech_name)))
    group by 1$q$);
    execute d;
  end if;
end $$;

-- Per-job pay: optionally only what hasn't been paid job-by-job (pay runs use unpaid only; the
-- dashboard shows everything and marks what's paid).
drop function if exists public.payroll_per_job_pay(timestamptz, timestamptz);
create or replace function public.payroll_per_job_pay(p_start timestamptz, p_end timestamptz, p_unpaid_only boolean default false)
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
       and (not p_unpaid_only or not exists (
             select 1 from public.job_payouts jp join public.profiles pr on pr.id = x.payee
              where jp.job_id = x.job_id and jp.kind = 'per_job' and (jp.profile_id = x.payee or jp.worker_key = lower(btrim(pr.name)))))
     group by x.payee;
end $$;
revoke execute on function public.payroll_per_job_pay(timestamptz, timestamptz, boolean) from anon;
grant execute on function public.payroll_per_job_pay(timestamptz, timestamptz, boolean) to authenticated;
