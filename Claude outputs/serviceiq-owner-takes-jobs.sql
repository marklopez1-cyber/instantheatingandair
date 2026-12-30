-- ServiceIQ: let an owner or office admin also take jobs ("Also takes jobs" on the Team page),
-- without changing their role. They become assignable on the schedule; online / AI booking stays
-- off for them until it's turned on.

alter table public.profiles add column if not exists takes_jobs boolean not null default false;

-- Toggle (admins for anyone in their company; owners' own rows only by an owner).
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
         -- Opting in starts with online/AI booking off; turn "Booking" on separately if wanted.
         online_booking_available = case when coalesce(p_enabled, false) and not takes_jobs and role <> 'tech' then false else online_booking_available end
   where id = p_user and company_id = my_company();
end $$;
revoke execute on function public.set_member_takes_jobs(uuid, boolean) from anon;
grant execute on function public.set_member_takes_jobs(uuid, boolean) to authenticated;

-- Team list returns the new flag.
drop function if exists public.company_members();
create function public.company_members()
returns table(id uuid, name text, email text, role text, active boolean, created_at timestamptz, commission_pct numeric, commission_enabled boolean, photo_url text, online_booking_available boolean, tip_share_pct numeric, truck_location_id uuid, commission_includes_parts boolean, phone text, color text, takes_jobs boolean)
language sql stable security definer set search_path to 'public' as $function$
  select p.id, p.name, u.email::text, p.role, p.active, p.created_at, p.commission_pct,
         p.commission_enabled, p.photo_url, p.online_booking_available, p.tip_share_pct,
         p.truck_location_id, coalesce(p.commission_includes_parts, false), p.phone, p.color, p.takes_jobs
  from public.profiles p join auth.users u on u.id = p.id
  where p.company_id = my_company() and is_admin()
  order by (case p.role when 'owner' then 0 when 'admin' then 1 else 2 end), coalesce(p.name, u.email::text);
$function$;
grant execute on function public.company_members() to authenticated;

-- Everywhere "who can be assigned / booked" was technicians only, now also includes people who take jobs.
do $$
declare r record; d text;
begin
  for r in select p.oid from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('company_assignable_techs', '_booking_slot', 'booking_open_starts', 'booking_open_starts_v2', 'booking_page')
  loop
    d := pg_get_functiondef(r.oid);
    if position('p.takes_jobs' in d) = 0 then
      d := replace(d, $q$p.role = 'tech'$q$, $q$(p.role = 'tech' or p.takes_jobs)$q$);
      execute d;
    end if;
  end loop;
end $$;
