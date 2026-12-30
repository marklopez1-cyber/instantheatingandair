-- ServiceIQ: clear placeholder service-location names. Housecall Pro imports saved the address
-- TYPE ("service" / "billing") as the location name, and New customer used "Service address".
-- These aren't real names, so set them to blank. Names people typed are untouched.
update public.properties
   set nickname = null
 where lower(btrim(nickname)) in ('service', 'billing', 'service address', 'billing address');

-- Check: what names remain.
select nickname, count(*) from public.properties where nickname is not null group by 1 order by 2 desc;
