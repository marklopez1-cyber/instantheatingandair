-- ServiceIQ: fix the scheduled jobs (reminders etc.) that are being rejected with 401 Unauthorized.
-- The jobs send a cron secret that no longer matches CRON_SECRET on Railway. This moves the secret
-- out of the job text into Supabase Vault, so all jobs read one value you control.
--
-- BEFORE running:
--   1) Choose a new long random secret (e.g. from your password manager).
--   2) In Railway → ServiceIQ service → Variables, set CRON_SECRET to it and let it redeploy.
--   3) Paste the SAME value below where it says PASTE_YOUR_NEW_CRON_SECRET_HERE.

-- Store (or replace) the secret in Vault.
do $$
declare v_id uuid;
begin
  select id into v_id from vault.secrets where name = 'cron_secret';
  if v_id is null then
    perform vault.create_secret('PASTE_YOUR_NEW_CRON_SECRET_HERE', 'cron_secret', 'ServiceIQ cron → app auth (must equal CRON_SECRET on Railway)');
  else
    perform vault.update_secret(v_id, 'PASTE_YOUR_NEW_CRON_SECRET_HERE');
  end if;
end $$;

-- Re-point every job at the Vault secret (sent as a header, never in the URL).
do $$
declare r record;
begin
  for r in select * from (values
    ('maintenance-reminders-daily', 'maintenance-reminders'),
    ('weekly-invoice-reminders',    'invoice-reminders'),
    ('appointment-reminders',       'appointment-reminders'),
    ('review-nudges',               'review-nudges'),
    ('telephony-provisioning',      'telephony-provisioning')
  ) as t(jobname, path) loop
    perform cron.alter_job(
      (select jobid from cron.job where jobname = r.jobname),
      command := format($c$
  select net.http_post(
    url := 'https://serviceiq.appdepot.net/api/cron/%s',
    headers := jsonb_build_object('Content-Type', 'application/json',
      'x-cron-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'cron_secret')),
    timeout_milliseconds := 60000
  );
$c$, r.path));
  end loop;
end $$;

-- Check: every job should now mention vault, not a password.
select jobname, schedule, active, position('vault' in command) > 0 as uses_vault from cron.job order by jobid;
