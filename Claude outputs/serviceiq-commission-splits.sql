-- ServiceIQ: commission splits when more than one technician is on a job (ServiceTitan-style).
--   • New jobs: the FIRST technician assigned gets 100% of the commission.
--   • Admins can change it on the invoice: Split evenly, Custom % (must total 100%), or By time on job
--     (each tech's share of the job time they logged).
--   • A Custom split resets to "First tech" if technicians are added/removed before the job is done.
--   • Jobs that existed before this change keep the even split they've always had (so this period's
--     Team pay doesn't change under you) — an admin can switch any of them on the invoice.

alter table public.jobs add column if not exists commission_split text
  check (commission_split in ('first', 'even', 'custom', 'time'));
alter table public.jobs alter column commission_split set default 'first';   -- existing rows stay NULL = even

create table if not exists public.job_commission_splits (
  job_id uuid not null references public.jobs(id) on delete cascade,
  company_id uuid not null default public.my_company() references public.companies(id) on delete cascade,
  tech_key text not null,                         -- lower(trim(token)) from jobs.assigned
  pct numeric(6,2) not null check (pct >= 0 and pct <= 100),
  primary key (job_id, tech_key)
);
alter table public.job_commission_splits enable row level security;
drop policy if exists "commission splits admin" on public.job_commission_splits;
create policy "commission splits admin" on public.job_commission_splits for all
  using (company_id = public.my_company() and public.is_admin())
  with check (company_id = public.my_company() and public.is_admin());

-- The technicians on a job, in the order they were assigned (first = lead), de-duplicated.
create or replace function public._job_techs(p_assigned text)
returns text[] language sql immutable as $$
  select coalesce(array_agg(tok order by ord), '{}') from (
    select btrim(t) as tok, min(o) as ord
      from unnest(string_to_array(coalesce(p_assigned, ''), ',')) with ordinality u(t, o)
     where btrim(t) <> '' group by btrim(t)
  ) x;
$$;

-- Commission rows (feeds Team pay, pay runs and the dashboard). Same output as before; each tech's
-- share now follows the job's split instead of always dividing evenly.
create or replace function public._commission_rows(p_company uuid, p_start timestamptz)
returns table(tech_name text, invoice_id uuid, number text, customer text, paid_at timestamptz, total numeric, parts numeric, base numeric, num_techs integer, share numeric, job_id uuid, job_number text)
language sql stable security definer set search_path to 'public' as $function$
  with cfg as (
    select coalesce(cis.tech_commission_pct, 0) as pct,
           cis.commission_eligible_from as elig_from,
           coalesce((select nullif(trim(c.settings->>'timezone'),'') from companies c where c.id = p_company), 'America/Phoenix') as tz
    from company_invoice_settings cis where cis.company_id = p_company
  ),
  paid as (
    select i.id, i.number, i.total, i.job_id, i.customer_id,
           coalesce(i.parts_amount, 0) as parts,
           max(coalesce(pm.paid_at, pm.created_at)) as paid_at
    from invoices i
    join payments pm on pm.invoice_id = i.id
    where i.company_id = p_company and i.job_id is not null and i.total > 0
    group by i.id, i.number, i.total, i.job_id, i.customer_id, i.parts_amount
    having sum(pm.amount) >= i.total - 0.005
  ),
  scoped as (
    select p.*, j.number as job_number, j.commission_includes_parts as job_incl,
           coalesce(j.commission_split, 'even') as mode,
           public._job_techs(j.assigned) as techs
    from paid p join jobs j on j.id = p.job_id
    where p.paid_at >= p_start
      and coalesce(j.commission_exempt, false) = false
      and j.completed_at is not null
      and ((select elig_from from cfg) is null
           or (j.completed_at at time zone (select tz from cfg))::date >= (select elig_from from cfg))
  ),
  r as (
    select s.id, s.number, c.name as customer, s.paid_at, s.total, s.parts, s.job_id, s.job_number,
           t.tk, cardinality(s.techs) as num_techs,
           rp.name as rp_name, rp.profile_id, rp.commission_enabled,
           case when coalesce(s.job_incl, rp.commission_includes_parts, false) then s.total else greatest(s.total - s.parts, 0) end as base,
           coalesce(rp.commission_pct, (select pct from cfg)) as rate,
           case
             when s.mode = 'custom' and exists (select 1 from job_commission_splits cs where cs.job_id = s.job_id)
               then coalesce((select cs.pct from job_commission_splits cs where cs.job_id = s.job_id and cs.tech_key = lower(t.tk)), 0) / 100.0
             when s.mode = 'time' and coalesce(tm.total_s, 0) > 0
               then coalesce((select sum(extract(epoch from coalesce(te.ended_at, now()) - te.started_at))
                                from time_entries te where te.job_id = s.job_id and te.kind = 'job' and te.profile_id = rp.profile_id), 0) / tm.total_s
             when s.mode = 'even' then 1.0 / cardinality(s.techs)
             else case when t.pos = 1 then 1.0 else 0 end      -- 'first' (also Custom with no %s, or By time with no time logged)
           end as frac
    from scoped s
    cross join lateral unnest(s.techs) with ordinality as t(tk, pos)
    left join lateral public._assigned_profile(p_company, t.tk) rp on true
    left join lateral (
      select sum(extract(epoch from coalesce(te.ended_at, now()) - te.started_at)) as total_s
        from time_entries te
       where te.job_id = s.job_id and te.kind = 'job'
         and te.profile_id in (select ap.profile_id from unnest(s.techs) x cross join lateral public._assigned_profile(p_company, x) ap)
    ) tm on true
    left join customers c on c.id = s.customer_id
    where cardinality(s.techs) > 0
  )
  select coalesce(r.rp_name, r.tk), r.id, r.number, r.customer, r.paid_at, r.total, r.parts, r.base, r.num_techs,
         round(r.base * r.rate / 100.0 * r.frac, 2), r.job_id, r.job_number
    from r
   where coalesce(r.commission_enabled, true) = true
     and r.frac > 0
     and not exists (select 1 from public._job_contractor_pay(p_company) cp where cp.job_id = r.job_id and cp.payee = r.profile_id);
$function$;

-- A Custom split resets to "First tech" when technicians change before the job is done.
create or replace function public.jobs_reset_custom_split()
returns trigger language plpgsql security definer set search_path to 'public' as $$
begin
  if old.completed_at is null and new.commission_split = 'custom'
     and (select array_agg(lower(x) order by lower(x)) from unnest(public._job_techs(new.assigned)) x)
         is distinct from (select array_agg(lower(x) order by lower(x)) from unnest(public._job_techs(old.assigned)) x) then
    new.commission_split := 'first';
    delete from public.job_commission_splits where job_id = new.id;
  end if;
  return new;
end $$;
drop trigger if exists trg_jobs_reset_custom_split on public.jobs;
create trigger trg_jobs_reset_custom_split before update of assigned on public.jobs
  for each row execute function public.jobs_reset_custom_split();

-- Invoice card data: the job's split and each tech's custom % and logged minutes.
create or replace function public.job_commission_split(p_job uuid)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare v_co uuid; v_assigned text; v_mode text; v_done timestamptz;
begin
  select company_id, assigned, coalesce(commission_split, 'even'), completed_at into v_co, v_assigned, v_mode, v_done from jobs where id = p_job;
  if v_co is null or v_co is distinct from public.my_company() or not public.is_admin() then raise exception 'not authorized'; end if;
  return jsonb_build_object('mode', v_mode, 'completed', v_done is not null, 'techs', coalesce((
    select jsonb_agg(jsonb_build_object(
      'key', lower(t.tk), 'name', coalesce(ap.name, t.tk),
      'pct', (select cs.pct from job_commission_splits cs where cs.job_id = p_job and cs.tech_key = lower(t.tk)),
      'minutes', round(coalesce((select sum(extract(epoch from coalesce(te.ended_at, now()) - te.started_at)) / 60.0
                                   from time_entries te where te.job_id = p_job and te.kind = 'job' and te.profile_id = ap.profile_id), 0))
    ) order by t.pos)
    from unnest(public._job_techs(v_assigned)) with ordinality t(tk, pos)
    left join lateral public._assigned_profile(v_co, t.tk) ap on true), '[]'::jsonb));
end $$;
revoke execute on function public.job_commission_split(uuid) from anon;
grant execute on function public.job_commission_split(uuid) to authenticated;

-- Save the split (admins). Custom %s must cover only this job's techs and total exactly 100.
create or replace function public.set_job_commission_split(p_job uuid, p_mode text, p_splits jsonb default null)
returns void language plpgsql security definer set search_path to 'public' as $$
declare v_co uuid; v_assigned text; v_keys text[]; v_sum numeric;
begin
  select company_id, assigned into v_co, v_assigned from jobs where id = p_job;
  if v_co is null or v_co is distinct from public.my_company() or not public.is_admin() then raise exception 'not authorized'; end if;
  if p_mode not in ('first', 'even', 'custom', 'time') then raise exception 'bad split type'; end if;
  delete from job_commission_splits where job_id = p_job;
  if p_mode = 'custom' then
    v_keys := (select array_agg(lower(x)) from unnest(public._job_techs(v_assigned)) x);
    if exists (select 1 from jsonb_each_text(coalesce(p_splits, '{}')) e where not (lower(e.key) = any(coalesce(v_keys, '{}')))) then
      raise exception 'Split includes someone who isn''t on this job.';
    end if;
    select coalesce(sum((e.value)::numeric), 0) into v_sum from jsonb_each_text(coalesce(p_splits, '{}')) e;
    if abs(v_sum - 100) > 0.01 then raise exception 'Splits must add up to 100%% (they add up to %).', v_sum; end if;
    insert into job_commission_splits (job_id, company_id, tech_key, pct)
      select p_job, v_co, lower(e.key), round((e.value)::numeric, 2) from jsonb_each_text(p_splits) e where (e.value)::numeric > 0;
  end if;
  update jobs set commission_split = p_mode where id = p_job;
end $$;
revoke execute on function public.set_job_commission_split(uuid, text, jsonb) from anon;
grant execute on function public.set_job_commission_split(uuid, text, jsonb) to authenticated;
