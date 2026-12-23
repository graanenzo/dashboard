-- Mengsels die los per kg verkocht worden (soort grondstof) hebben geen netto_gram: reken dan per kg.
-- Een recept met een regel zonder kg (bijv. in scheppen) krijgt geen inkoopprijs.
create or replace function private.mengsel_kostprijzen_bijwerken()
returns void language sql security definer set search_path to '' as $$
  with regel as (
    select r.mengsel_id, r.kg, private.mengsel_regel_prijs(r) as prijs, a.inkoop_datum
    from public.mengsel_regels r left join public.artikelen a on a.id = r.artikel_id
  ), kost as (
    select m.id, m.naam,
           case when m.vraag is null and bool_and(r.prijs is not null and r.kg is not null) then sum(r.kg * r.prijs) / sum(r.kg) end as per_kg,
           min(r.inkoop_datum) as datum
    from public.mengsels m join regel r on r.mengsel_id = m.id group by m.id
  ), nieuw as (
    select p.artikel_id, round(k.per_kg * case when a.soort in ('grondstof', 'mengsel') then 1 else a.netto_gram / 1000 end, 2) as prijs, k.datum, 'recept ' || k.naam as bron
    from public.mengsel_producten p join kost k on k.id = p.mengsel_id join public.artikelen a on a.id = p.artikel_id
  )
  update public.artikelen a
     set inkoopprijs = n.prijs,
         inkoop_datum = case when n.prijs is not null then n.datum end,
         inkoop_bron = case when n.prijs is not null then n.bron end
    from nieuw n
   where a.id = n.artikel_id
     and (a.inkoopprijs is null or a.inkoop_bron like 'recept %')
     and (a.inkoopprijs, a.inkoop_datum, a.inkoop_bron) is distinct from
         (n.prijs, case when n.prijs is not null then n.datum end, case when n.prijs is not null then n.bron end)
     and (n.prijs is not null or a.inkoop_bron like 'recept %');
$$;
