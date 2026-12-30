-- Run this in the Supabase SQL editor (Dashboard → SQL Editor → New query → paste → Run).
-- Makes the job the source of truth for manual discounts: set_job_discount writes the discount on
-- the job AND cascades it to the job's unpaid invoices, so it reflects on the invoice immediately
-- and can't be wiped by the job→invoice re-sync. Company-scoped + security-definer so technicians
-- (not just admins) can apply discounts.

create or replace function public.set_job_discount(p_job uuid, p_discount numeric, p_label text)
 returns void
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare v_company uuid; v_amt numeric; v_lbl text; r record; v_d numeric;
begin
  select company_id into v_company from public.jobs where id = p_job;
  if v_company is null then raise exception 'job not found'; end if;
  if v_company is distinct from public.my_company() then raise exception 'not authorized'; end if;

  v_amt := greatest(coalesce(p_discount, 0), 0);
  v_lbl := case when v_amt > 0 then p_label else null end;

  update public.jobs set discount = v_amt, discount_label = v_lbl where id = p_job;

  -- Cascade to the job's unpaid invoices (skip anything already paid, to protect the paid record).
  for r in
    select i.id, coalesce(i.subtotal, 0) as subtotal, coalesce(i.tax, 0) as tax
    from public.invoices i
    where i.job_id = p_job and i.company_id = v_company
      and not exists (select 1 from public.payments p where p.invoice_id = i.id)
  loop
    v_d := least(v_amt, r.subtotal);
    update public.invoices
      set discount = v_d,
          discount_label = case when v_d > 0 then v_lbl else null end,
          member_discount = false,
          total = round(greatest(r.subtotal - v_d, 0) + r.tax, 2),
          updated_at = now()
      where id = r.id;
  end loop;
end $function$;

grant execute on function public.set_job_discount(uuid, numeric, text) to authenticated;
