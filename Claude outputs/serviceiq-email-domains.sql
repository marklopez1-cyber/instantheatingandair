-- ServiceIQ: tenant custom email domains (Resend). Paste into Supabase SQL Editor and Run.
alter table public.company_invoice_settings
  add column if not exists email_domain text,
  add column if not exists email_domain_id text,
  add column if not exists email_domain_status text,
  add column if not exists email_domain_records jsonb,
  add column if not exists email_domain_checked_at timestamptz;

create unique index if not exists company_invoice_settings_email_domain_unique
  on public.company_invoice_settings (lower(email_domain)) where email_domain is not null;
