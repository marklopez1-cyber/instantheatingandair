-- ServiceIQ: tenant phone provisioning + texting registration. Paste into Supabase SQL Editor and Run.

alter table public.company_telephony
  add column if not exists number_status text,
  add column if not exists number_order_id text,
  add column if not exists telnyx_number_id text,
  add column if not exists provision_error text,
  add column if not exists provisioned_at timestamptz,
  add column if not exists sms_status text;

create unique index if not exists company_telephony_did_unique
  on public.company_telephony ((right(regexp_replace(phone_number, '\D', '', 'g'), 10)))
  where phone_number is not null;

create table if not exists public.sms_registrations (
  company_id uuid primary key references public.companies(id) on delete cascade,
  entity_type text, legal_name text, display_name text, ein text,
  first_name text, last_name text, email text, phone text, mobile_phone text,
  street text, city text, state text, postal text, website text, vertical text,
  brand_id text, brand_status text, identity_status text,
  campaign_id text, campaign_status text, assignment_status text,
  otp_sent_at timestamptz, failure_reason text,
  submitted_at timestamptz, approved_at timestamptz,
  updated_at timestamptz not null default now()
);
alter table public.sms_registrations enable row level security;
drop policy if exists "sms registration read" on public.sms_registrations;
create policy "sms registration read" on public.sms_registrations for select
  using ((company_id = public.my_company() and public.is_admin()) or public.is_platform_admin());

create or replace function public.guard_operator_telephony_cols()
returns trigger language plpgsql set search_path = public as $$
begin
  -- Operator-managed columns: tenant users (direct API) can't change the company's number,
  -- its provisioning/texting status, or the AI receptionist. Server code (service role) and
  -- platform admins can.
  if current_user in ('authenticated','anon') and not coalesce(public.is_platform_admin(), false) then
    if tg_op = 'INSERT' then
      new.phone_number := null; new.caller_id := null;
      new.number_status := null; new.number_order_id := null; new.telnyx_number_id := null;
      new.provision_error := null; new.provisioned_at := null; new.sms_status := null;
      new.ai_receptionist_enabled := false; new.ai_business_fallback := false;
      new.ai_after_hours_destination := null; new.ai_emergency_fee := null; new.ai_oncall_number := null;
      new.ai_agent_token := null; new.ai_spoken_name := null;
    else
      new.phone_number := old.phone_number; new.caller_id := old.caller_id;
      new.number_status := old.number_status; new.number_order_id := old.number_order_id;
      new.telnyx_number_id := old.telnyx_number_id; new.provision_error := old.provision_error;
      new.provisioned_at := old.provisioned_at; new.sms_status := old.sms_status;
      new.ai_receptionist_enabled := old.ai_receptionist_enabled; new.ai_business_fallback := old.ai_business_fallback;
      new.ai_after_hours_destination := old.ai_after_hours_destination; new.ai_emergency_fee := old.ai_emergency_fee;
      new.ai_oncall_number := old.ai_oncall_number; new.ai_agent_token := old.ai_agent_token; new.ai_spoken_name := old.ai_spoken_name;
    end if;
  end if;
  return new;
end $$;
drop trigger if exists trg_guard_operator_telephony on public.company_telephony;
create trigger trg_guard_operator_telephony before insert or update on public.company_telephony
  for each row execute function public.guard_operator_telephony_cols();

-- Customer-facing phone on the public booking / legal pages = the tenant's main business phone.
create or replace function public.tenant_public(p_slug text) returns jsonb
language sql stable security definer set search_path to 'public' as $function$
  select case when co.id is null then null else jsonb_build_object(
    'company_id', co.id,
    'name', coalesce(t.company_name, co.name),
    'phone', coalesce(nullif(btrim(s.invoice_phone), ''), t.phone_number, t.caller_id),
    'email', coalesce(s.reply_to, s.from_email),
    'address', s.business_address,
    'review_url', s.review_url
  ) end
  from companies co
  left join company_telephony t on t.company_id = co.id
  left join company_invoice_settings s on s.company_id = co.id
  where co.slug = p_slug;
$function$;

-- Appointment text reminders only for tenants whose number is cleared for texting.
create or replace function public.jobs_due_customer_reminder(p_lead_min integer default 1440, p_grace_min integer default 45)
returns table(id uuid, company_id uuid, phone text, first_name text, company_name text, from_number text, scheduled_start timestamptz, tz text, custom_body text)
language sql stable security definer set search_path to 'public' as $function$
  select j.id, j.company_id, cust.phone,
    coalesce(nullif(trim(cust.first_name),''), nullif(split_part(coalesce(cust.name,''),' ',1),''), 'there') as first_name,
    c.name as company_name, t.phone_number as from_number, j.scheduled_start,
    coalesce(nullif(trim(c.settings->>'timezone'),''),'America/Phoenix') as tz,
    s.appt_customer_reminder_body as custom_body
  from jobs j
  join companies c on c.id = j.company_id
  join company_invoice_settings s on s.company_id = j.company_id
  join customers cust on cust.id = j.customer_id
  left join company_telephony t on t.company_id = j.company_id
  where s.appt_customer_reminder_enabled = true and j.status = 'scheduled' and j.customer_reminder_at is null
    and cust.phone is not null and btrim(cust.phone) <> '' and coalesce(cust.sms_consent, true) <> false
    and t.phone_number is not null and coalesce(t.sms_status, 'approved') = 'approved'
    and j.scheduled_start > now() + make_interval(mins => (p_lead_min - p_grace_min))
    and j.scheduled_start <= now() + make_interval(mins => p_lead_min);
$function$;

-- Plan reminders: no from_number (→ email only) until the tenant's number is cleared for texting.
create or replace function public.memberships_due_for_reminder(p_days integer)
returns table(membership_id uuid, customer_id uuid, first_name text, phone text, email text, sms_consent boolean, company_name text, from_number text, from_email text, next_visit_due date, share_code text, sms_enabled boolean, email_enabled boolean, sms_body text, email_subject text, email_body text)
language sql security definer set search_path to 'public' as $function$
  select m.id, c.id, coalesce(nullif(split_part(trim(c.name),' ',1),''),'there'), c.phone, c.email, c.sms_consent,
    coalesce(t.company_name, co.name, 'your service provider'),
    case when coalesce(t.sms_status, 'approved') = 'approved' then coalesce(t.phone_number, t.caller_id) end,
    s.from_email, m.next_visit_due, m.share_code,
    coalesce(s.plan_reminder_sms_enabled, true), coalesce(s.plan_reminder_email_enabled, true),
    nullif(btrim(s.plan_reminder_sms_body), ''), nullif(btrim(s.plan_reminder_email_subject), ''), nullif(btrim(s.plan_reminder_email_body), '')
  from public.memberships m
  join public.customers c on c.id = m.customer_id
  left join public.companies co on co.id = m.company_id
  left join public.company_telephony t on t.company_id = m.company_id
  left join public.company_invoice_settings s on s.company_id = m.company_id
  where m.status = 'active' and m.next_visit_due is not null
    and m.next_visit_due <= current_date + coalesce(s.plan_reminder_lead_days, p_days)
    and m.visit_reminded_at is null;
$function$;

create or replace function public.memberships_due_for_renewal(p_days integer)
returns table(membership_id uuid, customer_id uuid, first_name text, phone text, email text, sms_consent boolean, company_name text, from_number text, from_email text, term_ends_on date, plan_name text, share_code text)
language sql security definer set search_path to 'public' as $function$
  select m.id, c.id, coalesce(nullif(split_part(trim(c.name),' ',1),''),'there'), c.phone, c.email, c.sms_consent,
    coalesce(t.company_name, co.name, 'your service provider'),
    case when coalesce(t.sms_status, 'approved') = 'approved' then coalesce(t.phone_number, t.caller_id) end,
    s.from_email, m.term_ends_on, m.plan_name, m.share_code
  from public.memberships m
  join public.customers c on c.id = m.customer_id
  left join public.companies co on co.id = m.company_id
  left join public.company_telephony t on t.company_id = m.company_id
  left join public.company_invoice_settings s on s.company_id = m.company_id
  left join public.service_plans sp on sp.id = m.plan_id
  where m.status in ('active','canceling') and m.term_ends_on is not null
    and coalesce(s.plan_renewal_reminder_enabled, true) and coalesce(sp.auto_renew, true) = false
    and m.term_ends_on <= current_date + coalesce(s.plan_renewal_lead_days, p_days)
    and m.term_ends_on >= current_date and m.renewal_reminded_at is null;
$function$;

-- Every 15 minutes: buy numbers for newly entitled tenants, finish pending orders, advance texting registration.
-- Reuses the appointment-reminders job's authenticated request (same cron secret header).
select cron.schedule('telephony-provisioning', '7,22,37,52 * * * *',
  replace((select command from cron.job where jobname = 'appointment-reminders'),
          '/api/cron/appointment-reminders', '/api/cron/telephony-provisioning'));
