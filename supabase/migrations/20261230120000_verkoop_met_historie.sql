-- Verkoopcijfers tellen ook de oude WooCommerce-bestellingen uit webshop_historie mee: alleen betaalde,
-- niet geannuleerde, en niet wat al in `bestellingen` staat. Oude regels alleen voor admins.
create or replace function private.web_regels(p_van timestamptz, p_tot timestamptz)
returns table(bon text, tijd timestamptz, product text, aantal numeric, prijs numeric)
language sql stable security definer set search_path to ''
as $$
  select b.id::text, coalesce(b.besteld_om, b.besteld_op::timestamptz), r.product, r.aantal::numeric, r.prijs
  from public.bestelregels r join public.bestellingen b on b.id = r.bestelling_id
  where b.bron = 'woocommerce' and coalesce(b.status, '') <> 'geannuleerd'
    and coalesce(b.besteld_om, b.besteld_op::timestamptz) >= p_van and coalesce(b.besteld_om, b.besteld_op::timestamptz) < p_tot
  union all
  select 'woo-' || h.woo_id, h.besteld_om, x.product, x.aantal, x.prijs
  from public.webshop_historie h cross join lateral jsonb_to_recordset(h.regels) as x(product text, aantal numeric, prijs numeric)
  where h.betaald_op is not null and h.status not in ('cancelled', 'failed', 'refunded', 'trash')
    and h.besteld_om >= p_van and h.besteld_om < p_tot
    and not exists (select 1 from public.bestellingen b where b.bron = 'woocommerce' and b.ordernummer = h.ordernummer)
    and (select private.mag_marges())
$$;
revoke all on function private.web_regels(timestamptz, timestamptz) from public, anon;
grant execute on function private.web_regels(timestamptz, timestamptz) to authenticated, service_role;

do $$
declare d text; n text;
begin
  d := pg_get_functiondef('public.verkoop_overzicht(timestamptz, timestamptz, text)'::regprocedure);
  if position('web_regels' in d) = 0 then
    n := regexp_replace(d, 'b\.id::text, coalesce\(b\.besteld_om, b\.besteld_op::timestamptz\), true\s+from bestelregels r\s+join bestellingen b on b\.id = r\.bestelling_id(.*?)where p_kanaal in \(''alles'', ''web''\).*?\), per as',
      E'r.bon, r.tijd, true\n    from private.web_regels(p_van, p_tot) r\\1where p_kanaal in (''alles'', ''web'')\n  ), per as');
    if n = d then raise exception 'verkoop_overzicht is gewijzigd; controleer met de hand'; end if;
    execute n;
  end if;
  d := pg_get_functiondef('public.verkoop_per_dag(timestamptz, timestamptz, text)'::regprocedure);
  if position('web_regels' in d) = 0 then
    n := regexp_replace(d, 'select \(coalesce\(b\.besteld_om.*?b\.besteld_op::timestamptz\) < p_tot\s+\)',
      E'select (r.tijd at time zone ''Europe/Amsterdam'')::date, r.bon, r.prijs, true\n    from private.web_regels(p_van, p_tot) r\n    where p_kanaal in (''alles'', ''web'')\n  )');
    if n = d then raise exception 'verkoop_per_dag is gewijzigd; controleer met de hand'; end if;
    execute n;
  end if;
end $$;
