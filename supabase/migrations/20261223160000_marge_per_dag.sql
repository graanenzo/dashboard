-- Marge per dag voor het verkoopdashboard. Alleen admin (private.mag_marges), net als verkoop_overzicht.
create or replace function public.marge_per_dag(p_van timestamptz, p_tot timestamptz, p_kanaal text default 'alles')
returns table(dag date, bonnen bigint, omzet_ex numeric, omzet_ex_met_inkoop numeric, inkoop numeric)
language sql stable security definer set search_path to 'public'
as $$
  with regels as (
    select r.artikel_id, r.aantal, r.bedrag, v.id::text as bon, v.tijd
    from verkoopregels r join verkopen v on v.id = r.verkoop_id
    where p_kanaal in ('alles', 'winkel') and v.geannuleerd_op is null and v.tijd >= p_van and v.tijd < p_tot
      and not (r.artikel_id is null and r.omschrijving in ('Statiegeld', 'Statiegeld retour'))
    union all
    select k.artikel_id, r.aantal * coalesce(k.aantal_per_stuk, 1), r.prijs, b.id::text, coalesce(b.besteld_om, b.besteld_op::timestamptz)
    from bestelregels r
    join bestellingen b on b.id = r.bestelling_id
    left join webshop_koppeling k on k.product_tekst = r.product
    where p_kanaal in ('alles', 'web') and b.bron = 'woocommerce' and coalesce(b.status, '') <> 'geannuleerd'
      and coalesce(b.besteld_om, b.besteld_op::timestamptz) >= p_van and coalesce(b.besteld_om, b.besteld_op::timestamptz) < p_tot
  )
  select (g.tijd at time zone 'Europe/Amsterdam')::date,
         count(distinct g.bon),
         sum(g.bedrag / (1 + coalesce(a.btw, 9) / 100)),
         coalesce(sum(g.bedrag / (1 + coalesce(a.btw, 9) / 100)) filter (where a.inkoopprijs is not null), 0),
         coalesce(sum(g.aantal * a.inkoopprijs) filter (where a.inkoopprijs is not null), 0)
  from regels g left join artikelen a on a.id = g.artikel_id
  where (select private.mag_marges())
  group by 1 order by 1
$$;
revoke all on function public.marge_per_dag(timestamptz, timestamptz, text) from public, anon;
grant execute on function public.marge_per_dag(timestamptz, timestamptz, text) to authenticated, service_role;
