-- ServiceIQ catch-up: estimate terms + per-item Taxable. Paste ALL of this into Supabase SQL Editor and Run.
alter table public.company_invoice_settings add column if not exists estimate_terms text;

alter table public.service_catalog     add column if not exists taxable boolean not null default true;
alter table public.service_lines       add column if not exists taxable boolean not null default true;
alter table public.invoice_line_items  add column if not exists taxable boolean not null default true;
alter table public.proposal_line_items add column if not exists taxable boolean not null default true;

-- Tax only on taxable lines (after their share of any discount). Invoices without line items yet
-- (or older ones) are taxed on the full amount, as before.
create or replace function public.invoices_apply_tax()
returns trigger language plpgsql set search_path = public as $$
declare v_net numeric; v_n int; v_tax_sum numeric; v_pos_sum numeric; v_taxable numeric;
begin
  if new.tax_pct is not null then
    v_net := greatest(coalesce(new.subtotal, 0) - coalesce(new.discount, 0), 0);
    select count(*), coalesce(sum(amount) filter (where taxable and amount > 0), 0), coalesce(sum(amount) filter (where amount > 0), 0)
      into v_n, v_tax_sum, v_pos_sum from public.invoice_line_items where invoice_id = new.id;
    if v_n = 0 or v_pos_sum <= 0 then v_taxable := v_net;
    else v_taxable := v_net * (v_tax_sum / v_pos_sum); end if;
    new.tax := round(v_taxable * new.tax_pct / 100, 2);
    new.total := round(v_net + new.tax, 2);
  end if;
  return new;
end $$;

-- When an invoice's lines change, recalculate its tax.
create or replace function public.invoice_lines_retax()
returns trigger language plpgsql security definer set search_path = public as $$
declare v uuid;
begin
  v := case when tg_op = 'DELETE' then old.invoice_id else new.invoice_id end;
  update public.invoices set tax_pct = tax_pct where id = v and tax_pct is not null;
  return null;
end $$;
drop trigger if exists trg_invoice_lines_retax on public.invoice_line_items;
create trigger trg_invoice_lines_retax after insert or delete or update of amount, taxable on public.invoice_line_items
  for each row execute function public.invoice_lines_retax();

-- Job ↔ invoice sync keeps each line's Taxable flag.
create or replace function public.pull_invoice_to_job(p_invoice_id uuid)
returns numeric language plpgsql security definer set search_path to 'public' as $function$
declare v_company uuid; v_job uuid;
begin
  select company_id, job_id into v_company, v_job from invoices where id = p_invoice_id;
  if v_company is null then raise exception 'invoice not found'; end if;
  if v_company is distinct from public.my_company() then raise exception 'not authorized'; end if;
  if v_job is null then return null; end if;
  delete from service_lines where parent_type = 'job' and parent_id = v_job;
  insert into service_lines (company_id, parent_type, parent_id, name, description, quantity, unit_price, amount, sort, source, taxable)
    select v_company, 'job', v_job, li.name, li.description, li.quantity, li.unit_price, li.amount, li.sort, 'manual', coalesce(li.taxable, true)
    from invoice_line_items li where li.invoice_id = p_invoice_id order by li.sort;
  return public.push_job_to_invoices(v_job);
end; $function$;

create or replace function public.push_job_to_invoices(p_job_id uuid)
returns numeric language plpgsql security definer set search_path to 'public' as $function$
declare v_company uuid; v_total numeric; r record; v_disc numeric;
begin
  select company_id into v_company from jobs where id = p_job_id;
  if v_company is null then raise exception 'job not found'; end if;
  if v_company is distinct from public.my_company() then raise exception 'not authorized'; end if;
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
end; $function$;

-- Estimate page/PDF: each line's Taxable flag and the company's sales-tax setting.
create or replace function public.proposal_for_token(p_token text)
returns jsonb language sql stable security definer set search_path to 'public' as $function$
  select jsonb_build_object(
    'proposal', jsonb_build_object(
      'id', p.id, 'number', p.number, 'title', p.title, 'status', p.status, 'intro', p.intro,
      'deposit_amount', p.deposit_amount, 'deposit_is_percent', p.deposit_is_percent, 'expires_on', p.expires_on,
      'selected_option_id', p.selected_option_id, 'signed_by_name', p.signed_by_name, 'signed_at', p.signed_at,
      'approved_at', p.approved_at, 'declined_at', p.declined_at, 'created_at', p.created_at, 'sent_at', p.sent_at,
      'deposit_pay_token', (select i.public_token from public.invoices i where i.proposal_id = p.id and coalesce(i.deposit_amount,0) > 0 order by i.created_at desc limit 1)),
    'company', jsonb_build_object(
      'name', coalesce(t.company_name, co.name, 'Your service provider'),
      'phone', coalesce(nullif(btrim(s.invoice_phone),''), t.phone_number),
      'email', nullif(btrim(coalesce(s.reply_to, s.from_email)),''),
      'logo_url', s.logo_url, 'business_address', s.business_address, 'terms_url', s.terms_url,
      'license_number', nullif(btrim(s.license_number),''), 'website_url', nullif(btrim(s.website_url),''),
      'estimate_terms', nullif(btrim(s.estimate_terms),''),
      'tax_rate_pct', case when coalesce(s.tax_enabled, false) and coalesce(s.tax_rate_pct, 0) > 0 then s.tax_rate_pct end),
    'customer', (select jsonb_build_object('name',c.name,'address_line',c.address_line,'city',c.city,'state',c.state,'postal',c.postal,'phone',c.phone,'email',c.email) from public.customers c where c.id = p.customer_id),
    'property', (select jsonb_build_object('address_line',pr.address_line,'city',pr.city,'state',pr.state,'postal',pr.postal) from public.properties pr where pr.id = p.property_id),
    'options', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', o.id, 'name', o.name, 'summary', o.summary, 'details', o.details, 'recommended', o.recommended, 'sort', o.sort,
        'subtotal', o.subtotal, 'price', o.price, 'image_url', o.image_url, 'image_url_2', o.image_url_2,
        'discount_label', o.discount_label, 'discount_type', o.discount_type, 'discount_value', o.discount_value,
        'lines', coalesce((select jsonb_agg(jsonb_build_object(
          'id', li.id, 'name', li.name, 'description', li.description, 'quantity', li.quantity, 'unit_price', li.unit_price,
          'amount', li.amount, 'optional', li.optional, 'photo_url', li.photo_url, 'sort', li.sort, 'taxable', coalesce(li.taxable, true)) order by li.sort)
          from public.proposal_line_items li where li.option_id = o.id), '[]'::jsonb)) order by o.sort)
      from public.proposal_options o where o.proposal_id = p.id), '[]'::jsonb)
  )
  from public.proposals p
  left join public.companies co on co.id = p.company_id
  left join public.company_telephony t on t.company_id = p.company_id
  left join public.company_invoice_settings s on s.company_id = p.company_id
  where p.public_token = p_token and length(coalesce(p_token,'')) >= 16
  limit 1;
$function$;
