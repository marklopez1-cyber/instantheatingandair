-- ServiceIQ: job checklists.
-- Admins build checklist templates (Business Setup → Checklists), optionally linked to price-book
-- services so they're added to a job automatically. Techs fill them in on the job and choose whether
-- to show them on the customer's invoice (online pay page + PDF).

-- ---------- Templates ----------
create table if not exists public.checklist_templates (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null default public.my_company() references public.companies(id) on delete cascade,
  name text not null,
  description text,
  active boolean not null default true,
  show_on_invoice_default boolean not null default false,
  sort integer not null default 0,
  created_at timestamptz not null default now()
);
create table if not exists public.checklist_template_items (
  id uuid primary key default gen_random_uuid(),
  template_id uuid not null references public.checklist_templates(id) on delete cascade,
  company_id uuid not null default public.my_company() references public.companies(id) on delete cascade,
  label text not null,
  kind text not null default 'check' check (kind in ('check', 'pass_fail', 'reading')),
  unit text,
  sort integer not null default 0
);
create index if not exists checklist_template_items_tpl on public.checklist_template_items(template_id, sort);
-- Price-book services that bring this checklist onto a job automatically.
create table if not exists public.checklist_template_services (
  template_id uuid not null references public.checklist_templates(id) on delete cascade,
  catalog_id uuid not null references public.service_catalog(id) on delete cascade,
  company_id uuid not null default public.my_company() references public.companies(id) on delete cascade,
  primary key (template_id, catalog_id)
);

-- ---------- On a job ----------
create table if not exists public.job_checklists (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null default public.my_company() references public.companies(id) on delete cascade,
  job_id uuid not null references public.jobs(id) on delete cascade,
  template_id uuid references public.checklist_templates(id) on delete set null,
  name text not null,
  show_on_invoice boolean not null default false,
  sort integer not null default 0,
  created_at timestamptz not null default now(),
  completed_at timestamptz
);
create index if not exists job_checklists_job on public.job_checklists(job_id);
create table if not exists public.job_checklist_items (
  id uuid primary key default gen_random_uuid(),
  job_checklist_id uuid not null references public.job_checklists(id) on delete cascade,
  company_id uuid not null default public.my_company() references public.companies(id) on delete cascade,
  label text not null,
  kind text not null default 'check' check (kind in ('check', 'pass_fail', 'reading')),
  unit text,
  sort integer not null default 0,
  status text check (status in ('done', 'na', 'pass', 'attention', 'fail')),
  value text,
  note text,
  updated_by uuid,
  updated_at timestamptz
);
create index if not exists job_checklist_items_cl on public.job_checklist_items(job_checklist_id, sort);

-- ---------- Access ----------
alter table public.checklist_templates enable row level security;
alter table public.checklist_template_items enable row level security;
alter table public.checklist_template_services enable row level security;
alter table public.job_checklists enable row level security;
alter table public.job_checklist_items enable row level security;

-- Templates: everyone in the company can read (to add one to a job); only admins change them.
drop policy if exists "tpl read" on public.checklist_templates;
create policy "tpl read" on public.checklist_templates for select using (company_id = public.my_company());
drop policy if exists "tpl admin" on public.checklist_templates;
create policy "tpl admin" on public.checklist_templates for all using (company_id = public.my_company() and public.is_admin()) with check (company_id = public.my_company() and public.is_admin());
drop policy if exists "tpl items read" on public.checklist_template_items;
create policy "tpl items read" on public.checklist_template_items for select using (company_id = public.my_company());
drop policy if exists "tpl items admin" on public.checklist_template_items;
create policy "tpl items admin" on public.checklist_template_items for all using (company_id = public.my_company() and public.is_admin()) with check (company_id = public.my_company() and public.is_admin());
drop policy if exists "tpl svc read" on public.checklist_template_services;
create policy "tpl svc read" on public.checklist_template_services for select using (company_id = public.my_company());
drop policy if exists "tpl svc admin" on public.checklist_template_services;
create policy "tpl svc admin" on public.checklist_template_services for all using (company_id = public.my_company() and public.is_admin()) with check (company_id = public.my_company() and public.is_admin());
-- Job checklists: the whole team works them.
drop policy if exists "job cl team" on public.job_checklists;
create policy "job cl team" on public.job_checklists for all using (company_id = public.my_company()) with check (company_id = public.my_company());
drop policy if exists "job cl items team" on public.job_checklist_items;
create policy "job cl items team" on public.job_checklist_items for all using (company_id = public.my_company()) with check (company_id = public.my_company());

-- ---------- Add a template to a job (copies its items; one copy per template per job) ----------
create or replace function public._add_checklist_to_job(p_company uuid, p_job uuid, p_template uuid)
returns uuid language plpgsql security definer set search_path to 'public' as $$
declare v_id uuid; v_t record;
begin
  select id, name, show_on_invoice_default into v_t from public.checklist_templates
   where id = p_template and company_id = p_company and active;
  if not found then return null; end if;
  if not exists (select 1 from public.jobs where id = p_job and company_id = p_company) then return null; end if;
  select id into v_id from public.job_checklists where job_id = p_job and template_id = p_template limit 1;
  if v_id is not null then return v_id; end if;
  insert into public.job_checklists (company_id, job_id, template_id, name, show_on_invoice, sort)
  values (p_company, p_job, p_template, v_t.name, v_t.show_on_invoice_default,
          coalesce((select max(sort) + 1 from public.job_checklists where job_id = p_job), 0))
  returning id into v_id;
  insert into public.job_checklist_items (job_checklist_id, company_id, label, kind, unit, sort)
  select v_id, p_company, i.label, i.kind, i.unit, i.sort
    from public.checklist_template_items i where i.template_id = p_template order by i.sort;
  return v_id;
end $$;
revoke execute on function public._add_checklist_to_job(uuid, uuid, uuid) from public, anon, authenticated;

create or replace function public.add_checklist_to_job(p_job uuid, p_template uuid)
returns uuid language sql security definer set search_path to 'public' as $$
  select public._add_checklist_to_job(public.my_company(), p_job, p_template);
$$;
revoke execute on function public.add_checklist_to_job(uuid, uuid) from anon;
grant execute on function public.add_checklist_to_job(uuid, uuid) to authenticated;

-- Auto-add: when a job gets a service linked to a checklist.
create or replace function public.job_checklist_autoadd()
returns trigger language plpgsql security definer set search_path to 'public' as $$
declare r record;
begin
  if new.parent_type <> 'job' then return new; end if;
  if tg_op = 'UPDATE' and lower(btrim(coalesce(new.name, ''))) = lower(btrim(coalesce(old.name, ''))) then return new; end if;
  for r in
    select distinct ts.template_id
      from public.service_catalog sc
      join public.checklist_template_services ts on ts.catalog_id = sc.id
      join public.checklist_templates t on t.id = ts.template_id and t.active
     where sc.company_id = new.company_id and lower(btrim(sc.name)) = lower(btrim(coalesce(new.name, '')))
  loop
    perform public._add_checklist_to_job(new.company_id, new.parent_id, r.template_id);
  end loop;
  return new;
end $$;
drop trigger if exists trg_job_checklist_autoadd on public.service_lines;
create trigger trg_job_checklist_autoadd after insert or update of name on public.service_lines
  for each row execute function public.job_checklist_autoadd();
