-- ServiceIQ: include the business slug in the customer estimate data, so the estimate PDF's
-- "approve online" link can use the branded /<business>/estimate/<code> address.
do $$
declare d text;
begin
  d := pg_get_functiondef('public.proposal_for_token'::regproc);
  if position('''slug''' in d) = 0 then
    d := replace(d, $q$'name', coalesce(t.company_name, co.name, 'Your service provider'),$q$,
                    $q$'name', coalesce(t.company_name, co.name, 'Your service provider'), 'slug', co.slug,$q$);
    execute d;
  end if;
end $$;
