-- ServiceIQ: appointment-email map shows an old location after the address changes.
-- Cause: when an address is updated (AI receptionist, online booking, or an office edit), the saved
-- map coordinates (lat/lng) from the OLD address were kept, so the email pinned the old spot.

-- 1) Whenever a customer's or property's address changes and the coordinates weren't updated in the
--    same save, clear them so they're re-looked-up from the new address.
create or replace function public.reset_geocode_on_address_change()
returns trigger language plpgsql set search_path = public as $$
begin
  if (new.address_line, new.city, new.state, new.postal) is distinct from
     (old.address_line, old.city, old.state, old.postal)
     and new.lat is not distinct from old.lat
     and new.lng is not distinct from old.lng then
    new.lat := null; new.lng := null; new.geocoded_at := null;
  end if;
  return new;
end $$;

drop trigger if exists trg_reset_geocode on public.customers;
create trigger trg_reset_geocode before update on public.customers
  for each row execute function public.reset_geocode_on_address_change();

drop trigger if exists trg_reset_geocode on public.properties;
create trigger trg_reset_geocode before update on public.properties
  for each row execute function public.reset_geocode_on_address_change();

-- 2) Let server-side senders (AI receptionist / online booking, which use the service role) save the
--    looked-up coordinates too. Signed-in users stay limited to their own company.
create or replace function public.cache_geocode(p_property uuid, p_customer uuid, p_lat double precision, p_lng double precision)
returns void language plpgsql security definer set search_path to 'public' as $function$
declare v_server boolean := coalesce(auth.role(), '') = 'service_role';
begin
  if p_property is not null then
    update public.properties set lat = p_lat, lng = p_lng, geocoded_at = now()
      where id = p_property and (v_server or company_id = my_company());
  elsif p_customer is not null then
    update public.customers set lat = p_lat, lng = p_lng, geocoded_at = now()
      where id = p_customer and (v_server or company_id = my_company());
  end if;
end $function$;

-- 3) Fix records already saved with stale coordinates: the customer whose address the AI just
--    updated (re-looked-up on the next email/map view).
update public.customers set lat = null, lng = null, geocoded_at = null
 where id = '8138203d-1333-40ad-a0dd-2ffc3c3ffd72';
