-- ServiceIQ: keep each line's Taxable setting in step with the price book.
-- Several ways of adding a line (New job, AI receptionist / online bookings, AI-drafted estimates,
-- New invoice) didn't pass the price book's Taxable flag, so the line defaulted to taxable.

-- The price book's Taxable flag for an item name in a company (null = not a price-book item).
create or replace function public._catalog_taxable(p_company uuid, p_name text)
returns boolean language sql stable security definer set search_path to 'public' as $$
  select bool_and(sc.taxable) from public.service_catalog sc
   where sc.company_id = p_company and lower(btrim(sc.name)) = lower(btrim(coalesce(p_name, '')))
     and coalesce(btrim(p_name), '') <> '';
$$;

-- 1) New lines: a price-book item that's set NOT taxable comes in not taxable, whichever screen or
--    automation added it. (A line someone deliberately marks taxable afterwards keeps that.)
create or replace function public.line_taxable_from_catalog()
returns trigger language plpgsql security definer set search_path to 'public' as $$
declare v_co uuid := new.company_id;
begin
  if coalesce(new.taxable, true) then
    if v_co is null and tg_table_name = 'invoice_line_items' then
      select company_id into v_co from public.invoices where id = new.invoice_id;
    end if;
    if v_co is not null and public._catalog_taxable(v_co, new.name) = false then new.taxable := false; end if;
  end if;
  return new;
end $$;
drop trigger if exists trg_line_taxable_from_catalog on public.service_lines;
create trigger trg_line_taxable_from_catalog before insert on public.service_lines
  for each row execute function public.line_taxable_from_catalog();
drop trigger if exists trg_line_taxable_from_catalog on public.proposal_line_items;
create trigger trg_line_taxable_from_catalog before insert on public.proposal_line_items
  for each row execute function public.line_taxable_from_catalog();
drop trigger if exists trg_line_taxable_from_catalog on public.invoice_line_items;
create trigger trg_line_taxable_from_catalog before insert on public.invoice_line_items
  for each row execute function public.line_taxable_from_catalog();

-- 2) Apply a price-book item's Taxable setting to OPEN work: estimates not yet approved, jobs that
--    aren't canceled and have no paid invoice, and unpaid invoices. Approved / paid work is never touched.
create or replace function public._apply_catalog_taxable(p_company uuid, p_name text, p_taxable boolean)
returns void language plpgsql security definer set search_path to 'public' as $$
declare v_name text := lower(btrim(coalesce(p_name, '')));
begin
  if v_name = '' then return; end if;
  update public.proposal_line_items pl set taxable = p_taxable
    from public.proposals p
   where p.id = pl.proposal_id and p.company_id = p_company
     and coalesce(p.status, '') not in ('approved', 'converted', 'declined')
     and lower(btrim(pl.name)) = v_name and pl.taxable is distinct from p_taxable;

  update public.invoice_line_items il set taxable = p_taxable
    from public.invoices i
   where i.id = il.invoice_id and i.company_id = p_company
     and coalesce(i.status, '') not in ('paid', 'voided', 'void', 'canceled')
     and not exists (select 1 from public.payments pm where pm.invoice_id = i.id)
     and lower(btrim(il.name)) = v_name and il.taxable is distinct from p_taxable;

  update public.service_lines sl set taxable = p_taxable
    from public.jobs j
   where sl.parent_type = 'job' and j.id = sl.parent_id and j.company_id = p_company
     and coalesce(j.status, '') not ilike '%cancel%'
     and not exists (select 1 from public.invoices i join public.payments pm on pm.invoice_id = i.id where i.job_id = j.id)
     and lower(btrim(sl.name)) = v_name and sl.taxable is distinct from p_taxable;
end $$;
revoke execute on function public._apply_catalog_taxable(uuid, text, boolean) from public, anon, authenticated;

-- …whenever an item's Taxable setting changes (single edit, bulk edit or CSV import).
create or replace function public.catalog_taxable_changed()
returns trigger language plpgsql security definer set search_path to 'public' as $$
begin
  if new.taxable is distinct from old.taxable then
    perform public._apply_catalog_taxable(new.company_id, new.name, coalesce(new.taxable, true));
  end if;
  return new;
end $$;
drop trigger if exists trg_catalog_taxable_changed on public.service_catalog;
create trigger trg_catalog_taxable_changed after update of taxable on public.service_catalog
  for each row execute function public.catalog_taxable_changed();

-- 3) One-time clean-up: line up open work with every price-book item marked NOT taxable today.
do $$
declare r record;
begin
  for r in select company_id, name from public.service_catalog where taxable = false loop
    perform public._apply_catalog_taxable(r.company_id, r.name, false);
  end loop;
end $$;
