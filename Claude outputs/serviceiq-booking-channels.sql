-- ServiceIQ: per team member, separately choose whether they can be booked by the ONLINE BOOKING page
-- and/or by the AI RECEPTIONIST. Applies to technicians and to owners/admins who "take jobs".

-- 1) New per-person flag for AI receptionist bookings (starts the same as their online booking setting).
alter table public.profiles add column if not exists ai_booking_available boolean not null default true;
update public.profiles set ai_booking_available = coalesce(online_booking_available, true);

-- 2) Slot check with a booking channel ('online' | 'ai').
create or replace function public._booking_slot(p_company uuid, p_start timestamptz, p_end timestamptz, p_exclude uuid, p_channel text)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $function$
declare v_all int; v_ntech int; v_load int; v_free int; v_id text; v_name text;
begin
  -- Company-wide event (holiday / closure) closes the block.
  if exists (select 1 from public.calendar_events e
              where e.company_id = p_company and e.tech_name is null
                and e.starts_at < p_end and e.ends_at > p_start) then
    return jsonb_build_object('open', false);
  end if;

  -- Everyone who works jobs (technicians + owners/admins who take jobs)…
  select count(*) into v_all from public.profiles p
   where p.company_id = p_company and p.active and (p.role = 'tech' or p.takes_jobs)
     and coalesce(btrim(p.name), '') <> '';
  -- …and of those, who can be booked through this channel.
  select count(*) into v_ntech from public.profiles p
   where p.company_id = p_company and p.active and (p.role = 'tech' or p.takes_jobs)
     and coalesce(btrim(p.name), '') <> ''
     and (case when p_channel = 'ai' then coalesce(p.ai_booking_available, true) else coalesce(p.online_booking_available, true) end);

  if v_all = 0 then
    -- No team members who work jobs (e.g. a one-person shop): one appointment at a time, unassigned.
    if exists (select 1 from public.jobs j
                where j.company_id = p_company and (p_exclude is null or j.id <> p_exclude)
                  and j.scheduled_start is not null and coalesce(j.status, '') not ilike '%cancel%'
                  and j.scheduled_start < p_end and public._job_end(j.scheduled_start, j.scheduled_end) > p_start) then
      return jsonb_build_object('open', false);
    end if;
    return jsonb_build_object('open', true, 'tech_id', null, 'tech', null);
  end if;
  -- People work jobs, but nobody is open to this channel → it can't book.
  if v_ntech = 0 then return jsonb_build_object('open', false); end if;

  -- Unassigned jobs in this window each need one of the free techs.
  select count(*) into v_load from public.jobs j
   where j.company_id = p_company and (p_exclude is null or j.id <> p_exclude)
     and j.scheduled_start is not null and coalesce(j.status, '') not ilike '%cancel%'
     and coalesce(btrim(j.assigned), '') = ''
     and j.scheduled_start < p_end and public._job_end(j.scheduled_start, j.scheduled_end) > p_start;

  select count(*) into v_free
    from public.profiles p join auth.users u on u.id = p.id
   where p.company_id = p_company and p.active and (p.role = 'tech' or p.takes_jobs)
     and coalesce(btrim(p.name), '') <> ''
     and (case when p_channel = 'ai' then coalesce(p.ai_booking_available, true) else coalesce(p.online_booking_available, true) end)
     and not public._booking_tech_busy(p_company, array_remove(array[lower(u.email::text), lower(btrim(p.name))], null), p_start, p_end, p_exclude);

  if v_free <= v_load then return jsonb_build_object('open', false); end if;

  select lower(u.email::text), btrim(p.name) into v_id, v_name
    from public.profiles p join auth.users u on u.id = p.id
   where p.company_id = p_company and p.active and (p.role = 'tech' or p.takes_jobs)
     and coalesce(btrim(p.name), '') <> ''
     and (case when p_channel = 'ai' then coalesce(p.ai_booking_available, true) else coalesce(p.online_booking_available, true) end)
     and not public._booking_tech_busy(p_company, array_remove(array[lower(u.email::text), lower(btrim(p.name))], null), p_start, p_end, p_exclude)
   order by btrim(p.name) limit 1;

  return jsonb_build_object('open', true, 'tech_id', v_id, 'tech', v_name);
end $function$;

-- Old 4-argument form = the online booking page (keeps book_appointment working unchanged).
create or replace function public._booking_slot(p_company uuid, p_start timestamptz, p_end timestamptz, p_exclude uuid default null)
returns jsonb language sql stable security definer set search_path to 'public' as $function$
  select public._booking_slot(p_company, p_start, p_end, p_exclude, 'online');
$function$;

-- 3) Open start times with a booking channel.
create or replace function public.booking_open_starts(p_company uuid, p_starts timestamptz[], p_exclude uuid, p_channel text)
returns timestamptz[] language sql stable security definer set search_path to 'public' as $function$
with s as (
  select distinct x as st, x + interval '3 hours' as en from unnest(coalesce(p_starts, '{}'::timestamptz[])) x where x > now()
), b as (select min(st) lo, max(en) hi from s),
allt as (
  select 1 from public.profiles p
   where p.company_id = p_company and p.active and (p.role = 'tech' or p.takes_jobs) and coalesce(btrim(p.name), '') <> ''
),
techs as (
  select lower(u.email::text) em, lower(btrim(p.name)) nm
    from public.profiles p join auth.users u on u.id = p.id
   where p.company_id = p_company and p.active and (p.role = 'tech' or p.takes_jobs) and coalesce(btrim(p.name), '') <> ''
     and (case when p_channel = 'ai' then coalesce(p.ai_booking_available, true) else coalesce(p.online_booking_available, true) end)
), jb as (
  select j.scheduled_start js, public._job_end(j.scheduled_start, j.scheduled_end) je,
         coalesce(array(select lower(btrim(t)) from unnest(string_to_array(coalesce(j.assigned, ''), ',')) t where btrim(t) <> ''), '{}'::text[]) toks
    from public.jobs j, b
   where j.company_id = p_company and (p_exclude is null or j.id <> p_exclude)
     and j.scheduled_start is not null and coalesce(j.status, '') not ilike '%cancel%'
     and j.scheduled_start < b.hi and j.scheduled_start > b.lo - interval '7 days'
), ev as (
  select e.starts_at es, e.ends_at ee, lower(btrim(e.tech_name)) tn
    from public.calendar_events e, b
   where e.company_id = p_company and e.starts_at < b.hi and e.ends_at > b.lo
)
select coalesce(array_agg(s.st order by s.st), '{}'::timestamptz[]) from s
 where not exists (select 1 from ev where ev.tn is null and ev.es < s.en and ev.ee > s.st)
   and case when (select count(*) from allt) = 0
            then not exists (select 1 from jb where jb.js < s.en and jb.je > s.st)
            when (select count(*) from techs) = 0 then false
            else (select count(*) from techs t
                   where not exists (select 1 from jb where jb.js < s.en and jb.je > s.st and jb.toks && array[t.em, t.nm])
                     and not exists (select 1 from ev where ev.tn in (t.em, t.nm) and ev.es < s.en and ev.ee > s.st))
                 > (select count(*) from jb where jb.js < s.en and jb.je > s.st and cardinality(jb.toks) = 0)
       end
$function$;

-- Old 3-argument form = online booking page (booking_open_starts_public keeps working unchanged).
create or replace function public.booking_open_starts(p_company uuid, p_starts timestamptz[], p_exclude uuid default null)
returns timestamptz[] language sql stable security definer set search_path to 'public' as $function$
  select public.booking_open_starts(p_company, p_starts, p_exclude, 'online');
$function$;

-- 4) The AI receptionist's booking + rescheduling use the AI channel.
do $$
declare r record; d text;
begin
  for r in select p.oid from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname in ('book_appointment_ai', 'reschedule_appointment_ai')
  loop
    d := pg_get_functiondef(r.oid);
    if position($q$, 'ai')$q$ in d) = 0 then
      d := regexp_replace(d, 'public\._booking_slot\(([^)]*)\)', 'public._booking_slot(\1, ''ai'')', 'g');
      execute d;
    end if;
  end loop;
end $$;

-- 5) Team page: toggle + list.
create or replace function public.set_member_ai_booking(p_user uuid, p_enabled boolean)
returns void language plpgsql security definer set search_path to 'public' as $$
begin
  if not is_admin() then raise exception 'forbidden'; end if;
  update public.profiles set ai_booking_available = coalesce(p_enabled, true)
   where id = p_user and company_id = my_company();
end $$;
revoke execute on function public.set_member_ai_booking(uuid, boolean) from anon;
grant execute on function public.set_member_ai_booking(uuid, boolean) to authenticated;

-- Turning on "Takes jobs" starts with BOTH online and AI booking off.
create or replace function public.set_member_takes_jobs(p_user uuid, p_enabled boolean)
returns void language plpgsql security definer set search_path to 'public' as $$
declare v_role text;
begin
  if not is_admin() then raise exception 'forbidden'; end if;
  select role into v_role from public.profiles where id = p_user and company_id = my_company();
  if v_role is null then raise exception 'not found'; end if;
  if v_role = 'owner' and (select role from public.profiles where id = auth.uid()) <> 'owner' then raise exception 'forbidden'; end if;
  update public.profiles
     set takes_jobs = coalesce(p_enabled, false),
         online_booking_available = case when coalesce(p_enabled, false) and not takes_jobs and role <> 'tech' then false else online_booking_available end,
         ai_booking_available = case when coalesce(p_enabled, false) and not takes_jobs and role <> 'tech' then false else ai_booking_available end
   where id = p_user and company_id = my_company();
end $$;

drop function if exists public.company_members();
create function public.company_members()
returns table(id uuid, name text, email text, role text, active boolean, created_at timestamptz, commission_pct numeric, commission_enabled boolean, photo_url text, online_booking_available boolean, tip_share_pct numeric, truck_location_id uuid, commission_includes_parts boolean, phone text, color text, takes_jobs boolean, ai_booking_available boolean)
language sql stable security definer set search_path to 'public' as $function$
  select p.id, p.name, u.email::text, p.role, p.active, p.created_at, p.commission_pct,
         p.commission_enabled, p.photo_url, p.online_booking_available, p.tip_share_pct,
         p.truck_location_id, coalesce(p.commission_includes_parts, false), p.phone, p.color, p.takes_jobs, p.ai_booking_available
  from public.profiles p join auth.users u on u.id = p.id
  where p.company_id = my_company() and is_admin()
  order by (case p.role when 'owner' then 0 when 'admin' then 1 else 2 end), coalesce(p.name, u.email::text);
$function$;
grant execute on function public.company_members() to authenticated;
