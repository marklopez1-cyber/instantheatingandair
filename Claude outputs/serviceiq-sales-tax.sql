-- ServiceIQ: default sales tax rate per tenant, applied to job invoices. Paste into Supabase SQL Editor and Run.
alter table public.company_invoice_settings add column if not exists tax_rate_pct numeric;
alter table public.invoices add column if not exists tax_pct numeric;

-- Keeps tax + total correct whenever an invoice with a tax rate changes (lines, discount, rate).
create or replace function public.invoices_apply_tax()
returns trigger language plpgsql set search_path = public as $$
declare v_taxable numeric;
begin
  if new.tax_pct is not null then
    v_taxable := greatest(coalesce(new.subtotal, 0) - coalesce(new.discount, 0), 0);
    new.tax := round(v_taxable * new.tax_pct / 100, 2);
    new.total := round(v_taxable + new.tax, 2);
  end if;
  return new;
end $$;

drop trigger if exists trg_invoices_apply_tax on public.invoices;
create trigger trg_invoices_apply_tax before insert or update on public.invoices
  for each row execute function public.invoices_apply_tax();
