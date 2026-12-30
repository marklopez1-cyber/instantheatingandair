-- ServiceIQ Time Cards: auto-stop time when a tech leaves the jobsite.

-- Per company: on/off + how far away counts as "left" (meters; 300 m ≈ 1,000 ft).
alter table public.company_invoice_settings
  add column if not exists geofence_auto_stop boolean not null default true,
  add column if not exists geofence_radius_m integer not null default 300;

-- Per person: 'shift' = clocks in/out for the day (stays clocked in when leaving a job; only the job
-- timer stops) · 'job' = paid for job time only (everything stops when they leave the jobsite).
alter table public.worker_pay_profiles
  add column if not exists time_mode text not null default 'shift';
alter table public.worker_pay_profiles drop constraint if exists worker_pay_profiles_time_mode_chk;
alter table public.worker_pay_profiles add constraint worker_pay_profiles_time_mode_chk check (time_mode in ('shift','job'));

-- Jobsite tracking state on the running job timer.
alter table public.time_entries
  add column if not exists site_lat double precision,
  add column if not exists site_lng double precision,
  add column if not exists last_onsite_at timestamptz,
  add column if not exists first_offsite_at timestamptz,
  add column if not exists auto_stopped_at timestamptz,
  add column if not exists geofence_paused boolean not null default false;
