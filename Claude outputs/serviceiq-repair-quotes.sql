-- ServiceIQ: repair quotes from technician findings.
-- Tech creates a repair quote from a job (one line per Caution / Fail, or blank for diagnostic jobs);
-- the homeowner ticks the repairs they want and signs (on the tech's device or from a text/email link);
-- approved repairs are added to the same job + invoice, and each finding is marked Repaired or
-- Declined by customer.

alter table public.proposals add column if not exists kind text not null default 'estimate';
alter table public.proposals add column if not exists source_job_id uuid references public.jobs(id) on delete set null;
create index if not exists proposals_source_job on public.proposals(source_job_id);
alter table public.proposal_line_items add column if not exists finding_item_id uuid references public.job_checklist_items(id) on delete set null;
alter table public.proposal_line_items add column if not exists selected boolean;
alter table public.job_checklist_items add column if not exists resolution text check (resolution in ('repaired', 'declined'));
alter table public.job_checklist_items add column if not exists resolution_at timestamptz;

-- Job lines → job total + unpaid invoices (no auth check; callers check). The existing
-- push_job_to_invoices keeps its company check and now calls this.
create or replace function public._push_job_lines_to_invoices(p_job_id uuid)
returns numeric language plpgsql security definer set search_path to 'public' as $$
declare v_company uuid; v_total numeric; r record; v_disc numeric;
begin
  select company_id into v_company from jobs where id = p_job_id;
  if v_company is null then raise exception 'job not found'; end if;
  v_total := coalesce((select sum(amount) from service_lines where parent_type = 'job' and parent_id = p_job_id), 0);
  update jobs set total = v_total where id = p_job_id and company_id = v_company;
  for r in
    select i.id, coalesce(i.discount, 0) as discount from invoices i
    where i.job_id = p_job_id and i.company_id = v_company and not exists (select 1 from payments p where p.invoice_id = i.id)
  loop
    delete from invoice_line_items where invoice_id = r.id;
    insert into invoice_line_items (company_id, invoice_id, name, description, quantity, unit_price, amount, sort, taxable)
      select v_company, r.id, sl.name, sl.description, sl.quantity, sl.unit_price, sl.amount, sl.sort, coalesce(sl.taxable, true)
      from service_lines sl where sl.parent_type = 'job' and sl.parent_id = p_job_id order by sl.sort;
    v_disc := least(greatest(r.discount, 0), v_total);
    update invoices set subtotal = v_total, tax = 0, discount = v_disc, total = round((v_total - v_disc)::numeric, 2) where id = r.id;
    perform public.invoice_apply_member_discount(r.id);
  end loop;
  return v_total;
end $$;
revoke execute on function public._push_job_lines_to_invoices(uuid) from public, anon, authenticated;

create or replace function public.push_job_to_invoices(p_job_id uuid)
returns numeric language plpgsql security definer set search_path to 'public' as $$
declare v_company uuid;
begin
  select company_id into v_company from jobs where id = p_job_id;
  if v_company is null then raise exception 'job not found'; end if;
  if v_company is distinct from public.my_company() then raise exception 'not authorized'; end if;
  return public._push_job_lines_to_invoices(p_job_id);
end $$;

-- Customer page data: proposal kind + each line's finding (status/label).
do $$
declare d text;
begin
  d := pg_get_functiondef('public.proposal_for_token'::regproc);
  if position('''kind''' in d) = 0 then
    d := replace(d, $q$'id', p.id, 'number', p.number,$q$, $q$'id', p.id, 'kind', coalesce(p.kind, 'estimate'), 'number', p.number,$q$);
    d := replace(d, $q$'taxable', coalesce(li.taxable, true))$q$,
      $q$'taxable', coalesce(li.taxable, true), 'selected', li.selected, 'finding_item_id', li.finding_item_id,
          'finding_status', (select ci.status from public.job_checklist_items ci where ci.id = li.finding_item_id),
          'finding_label', (select ci.label from public.job_checklist_items ci where ci.id = li.finding_item_id))$q$);
    execute d;
  end if;
end $$;

-- Homeowner approves the repairs they picked (an empty list = declines them all).
create or replace function public.proposal_approve_repairs(p_token text, p_line_ids uuid[], p_signature_url text, p_signed_by_name text)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare v_p record; v_opt uuid; v_sort int; v_n int; v_amt numeric; v_ids uuid[] := coalesce(p_line_ids, '{}');
begin
  select p.id, p.company_id, p.source_job_id, p.number, p.customer_id into v_p
    from public.proposals p
   where p.public_token = p_token and length(coalesce(p_token, '')) >= 16
     and p.kind = 'repair' and p.status in ('draft', 'sent', 'viewed') and p.source_job_id is not null;
  if not found then return null; end if;
  select id into v_opt from public.proposal_options where proposal_id = v_p.id order by sort limit 1;

  -- Record the choice on every line (discount lines go along when anything is approved).
  update public.proposal_line_items li
     set selected = case when li.amount < 0 then cardinality(v_ids) > 0 else li.id = any(v_ids) end
   where li.proposal_id = v_p.id;

  -- Approved repairs → the job (and through it, the unpaid invoice).
  select coalesce(max(sort), -1) + 1 into v_sort from public.service_lines where parent_type = 'job' and parent_id = v_p.source_job_id;
  insert into public.service_lines (company_id, parent_type, parent_id, name, description, quantity, unit_price, amount, kind, source, sort, taxable)
  select v_p.company_id, 'job', v_p.source_job_id, coalesce(nullif(btrim(li.name), ''), 'Repair'), li.description,
         coalesce(li.quantity, 1), coalesce(li.unit_price, li.amount), li.amount, 'flat', 'repair_quote',
         v_sort + row_number() over (order by li.sort) - 1, coalesce(li.taxable, true)
    from public.proposal_line_items li
   where li.proposal_id = v_p.id and li.selected and coalesce(li.amount, 0) <> 0
     and (li.optional is not true or li.id = any(v_ids));
  get diagnostics v_n = row_count;
  select coalesce(sum(amount), 0) into v_amt from public.proposal_line_items where proposal_id = v_p.id and selected;

  -- Findings: Repaired / Declined by customer.
  update public.job_checklist_items ci
     set resolution = case when li.selected then 'repaired' else 'declined' end, resolution_at = now()
    from public.proposal_line_items li
   where li.proposal_id = v_p.id and li.finding_item_id = ci.id;

  update public.proposals
     set selected_option_id = v_opt, signature_url = p_signature_url, signed_by_name = nullif(btrim(p_signed_by_name), ''),
         signed_at = now(), updated_at = now(),
         status = case when cardinality(v_ids) > 0 then 'approved' else 'declined' end,
         approved_at = case when cardinality(v_ids) > 0 then now() end,
         declined_at = case when cardinality(v_ids) > 0 then null else now() end
   where id = v_p.id;

  if v_n > 0 then perform public._push_job_lines_to_invoices(v_p.source_job_id); end if;

  return jsonb_build_object('ok', true, 'proposal_id', v_p.id, 'company_id', v_p.company_id, 'job_id', v_p.source_job_id,
    'number', v_p.number, 'approved_count', cardinality(v_ids), 'approved_total', v_amt,
    'customer_name', (select name from public.customers where id = v_p.customer_id));
end $$;
revoke execute on function public.proposal_approve_repairs(text, uuid[], text, text) from public;
grant execute on function public.proposal_approve_repairs(text, uuid[], text, text) to anon, authenticated;
