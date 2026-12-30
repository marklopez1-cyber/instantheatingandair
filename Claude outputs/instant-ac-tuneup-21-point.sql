-- Instant Heating and Air → "AC Tune-up" checklist: replace its items with the 21-point AC inspection
-- (keeps your own "Upload photo if data tags" item at the top). Checklists already on jobs are unchanged.
begin;
delete from public.checklist_template_items
 where template_id = '3828c6db-4dc0-431b-9c1e-8ead4b93214c';
insert into public.checklist_template_items (template_id, company_id, label, kind, unit, sort)
select '3828c6db-4dc0-431b-9c1e-8ead4b93214c', '6d06f776-a496-4c18-aa0a-66c7308c63ec', v.label, v.kind, v.unit, v.sort
from (values
  ('Upload photo if data tags', 'check', null, 0),
  ('Replace / inspect air filter', 'check', null, 1),
  ('Clean condenser coil', 'check', null, 2),
  ('Clean evaporator coil (visual)', 'check', null, 3),
  ('Capacitor', 'pass_fail', null, 4),
  ('Contactor', 'pass_fail', null, 5),
  ('Refrigerant charge', 'pass_fail', null, 6),
  ('Condensate drain clear', 'pass_fail', null, 7),
  ('Blower motor & wheel', 'pass_fail', null, 8),
  ('Electrical connections tightened', 'check', null, 9),
  ('Thermostat calibration', 'pass_fail', null, 10),
  ('Ductwork & insulation (accessible)', 'pass_fail', null, 11),
  ('Safety switches / float switch', 'pass_fail', null, 12),
  ('Outdoor fan motor', 'pass_fail', null, 13),
  ('Lubricate moving parts', 'check', null, 14),
  ('Disconnect & whip', 'pass_fail', null, 15),
  ('Supply air temperature', 'reading', '°F', 16),
  ('Return air temperature', 'reading', '°F', 17),
  ('Temperature split', 'reading', '°F', 18),
  ('Compressor amp draw', 'reading', 'A', 19),
  ('Suction pressure', 'reading', 'psi', 20),
  ('Line voltage', 'reading', 'V', 21)
) as v(label, kind, unit, sort);
commit;
