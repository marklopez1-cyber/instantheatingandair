-- ServiceIQ: estimate terms & policies + data for the printable estimate PDF. Paste into Supabase SQL Editor and Run.
alter table public.company_invoice_settings add column if not exists estimate_terms text;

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
      'estimate_terms', nullif(btrim(s.estimate_terms),'')),
    'customer', (select jsonb_build_object('name',c.name,'address_line',c.address_line,'city',c.city,'state',c.state,'postal',c.postal,'phone',c.phone,'email',c.email) from public.customers c where c.id = p.customer_id),
    'property', (select jsonb_build_object('address_line',pr.address_line,'city',pr.city,'state',pr.state,'postal',pr.postal) from public.properties pr where pr.id = p.property_id),
    'options', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', o.id, 'name', o.name, 'summary', o.summary, 'details', o.details, 'recommended', o.recommended, 'sort', o.sort,
        'subtotal', o.subtotal, 'price', o.price, 'image_url', o.image_url, 'image_url_2', o.image_url_2,
        'discount_label', o.discount_label, 'discount_type', o.discount_type, 'discount_value', o.discount_value,
        'lines', coalesce((select jsonb_agg(jsonb_build_object(
          'id', li.id, 'name', li.name, 'description', li.description, 'quantity', li.quantity, 'unit_price', li.unit_price,
          'amount', li.amount, 'optional', li.optional, 'photo_url', li.photo_url, 'sort', li.sort) order by li.sort)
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
