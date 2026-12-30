-- ServiceIQ Time Cards: time entries over 16 hours need a tenant admin's review.
-- Flagged = running for more than 16 hours (forgot to clock out), or a finished entry longer than
-- 16 hours that no admin has edited/confirmed yet. Editing the entry (with a reason) clears the flag.
create or replace function public.time_entries_needing_review()
returns table(id uuid, profile_id uuid, kind text, job_id uuid, started_at timestamptz, ended_at timestamptz, hours numeric)
language sql stable security definer set search_path = public as $$
  select e.id, e.profile_id, e.kind, e.job_id, e.started_at, e.ended_at,
         round((extract(epoch from (coalesce(e.ended_at, now()) - e.started_at)) / 3600)::numeric, 1)
  from public.time_entries e
  where e.company_id = public.my_company()
    and public.is_admin()
    and e.edited_at is null
    and coalesce(e.ended_at, now()) - e.started_at > interval '16 hours'
    and e.started_at > now() - interval '120 days'
  order by e.started_at;
$$;
revoke execute on function public.time_entries_needing_review() from anon;
grant execute on function public.time_entries_needing_review() to authenticated;
