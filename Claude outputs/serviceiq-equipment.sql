-- ServiceIQ: equipment records you can add/edit (customer page + job page), including details read
-- from a photo of the unit's data tag.
alter table public.equipment add column if not exists capacity text;        -- e.g. "3 ton", "80,000 BTU"
alter table public.equipment add column if not exists refrigerant text;     -- e.g. "R-410A", "R-22"
alter table public.equipment add column if not exists manufactured text;    -- "2014" or "2014-06" (from the tag / serial)
alter table public.equipment add column if not exists tag_photo_url text;
alter table public.equipment add column if not exists tag_photo_path text;
alter table public.equipment add column if not exists updated_at timestamptz not null default now();
alter table public.equipment alter column company_id set default public.my_company();
create index if not exists equipment_customer on public.equipment(customer_id);
create index if not exists equipment_property on public.equipment(property_id);
