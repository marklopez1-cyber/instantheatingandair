-- ServiceIQ: Price book — Services and Products. Paste into Supabase SQL Editor and Run.
alter table public.service_catalog add column if not exists kind text not null default 'service';
alter table public.service_catalog add column if not exists cost numeric;
alter table public.service_catalog add column if not exists unit text;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'service_catalog_kind_ck') then
    alter table public.service_catalog add constraint service_catalog_kind_ck check (kind in ('service','product'));
  end if;
end $$;
create index if not exists service_catalog_company_kind on public.service_catalog (company_id, kind, sort);
