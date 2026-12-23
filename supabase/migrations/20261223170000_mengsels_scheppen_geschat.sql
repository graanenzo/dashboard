-- Recepten in scheppen: elke schep telt als even zwaar, een schepje als een halve schep.
-- Alleen de verhouding telt mee in de prijs per kg. De uitkomst heet '(geschat)' tot elke regel een echt gewicht (kg) heeft.
create or replace function private.mengsel_regel_gewicht(r public.mengsel_regels)
returns numeric language sql immutable set search_path to '' as $$
  select coalesce(r.kg, r.hoeveelheid * case r.eenheid when 'gram' then 0.001 when 'schep' then 0.1 when 'schepje' then 0.05 end);
$$;
create or replace function private.mengsel_regel_geschat(r public.mengsel_regels)
returns boolean language sql immutable set search_path to '' as $$
  select r.kg is null and coalesce(r.eenheid <> 'gram', false);
$$;
revoke all on function private.mengsel_regel_gewicht(public.mengsel_regels), private.mengsel_regel_geschat(public.mengsel_regels) from public;

create or replace function private.mengsel_regel_prijs(r public.mengsel_regels, diepte integer default 0)
returns numeric language plpgsql stable security definer set search_path to '' as $$
declare v numeric; v_kg numeric; v_kost numeric; s public.mengsel_regels; p numeric;
begin
  if r.vraag is not null or diepte > 5 then return null; end if;
  if r.deel_mengsel_id is not null then
    if exists (select 1 from public.mengsels m where m.id = r.deel_mengsel_id and m.vraag is not null) then return null; end if;
    v_kg := 0; v_kost := 0;
    for s in select * from public.mengsel_regels x where x.mengsel_id = r.deel_mengsel_id loop
      p := private.mengsel_regel_prijs(s, diepte + 1);
      if p is null then return null; end if;
      v_kg := v_kg + private.mengsel_regel_gewicht(s); v_kost := v_kost + private.mengsel_regel_gewicht(s) * p;
    end loop;
    return v_kost / nullif(v_kg, 0);
  end if;
  if r.inkoopproduct_id is not null then
    select i.prijs_per_kg into v from public.inkoopproducten i where i.id = r.inkoopproduct_id;
    return v;
  end if;
  select case when a.soort in ('grondstof', 'mengsel') then a.inkoopprijs
              else a.inkoopprijs / (a.netto_gram / 1000) end
    into v from public.artikelen a where a.id = r.artikel_id;
  return v;
end $$;

create or replace function private.mengsel_kostprijzen_bijwerken()
returns void language sql security definer set search_path to '' as $$
  with regel as (
    select r.mengsel_id, private.mengsel_regel_gewicht(r) as kg, private.mengsel_regel_geschat(r) as geschat,
           private.mengsel_regel_prijs(r) as prijs, a.inkoop_datum
    from public.mengsel_regels r left join public.artikelen a on a.id = r.artikel_id
  ), kost as (
    select m.id, m.naam || case when bool_or(r.geschat) then ' (geschat)' else '' end as naam,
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

-- Ook de losse mixen met een schaplabel; kg is bij scheppen het gerekende gewicht. Alleen voor de admin.
create or replace function public.mengsel_overzicht()
returns table (id uuid, naam text, vraag text, producten uuid[], regels jsonb)
language sql stable security definer set search_path to '' as $$
  select m.id, m.naam, m.vraag,
         array(select p.artikel_id from public.mengsel_producten p where p.mengsel_id = m.id),
         (select jsonb_agg(jsonb_build_object(
                   'ingredient', r.ingredient, 'kg', private.mengsel_regel_gewicht(r), 'vraag', r.vraag,
                   'hoeveelheid', r.hoeveelheid, 'eenheid', r.eenheid, 'geschat', private.mengsel_regel_geschat(r),
                   'product', coalesce(d.naam, a.naam, i.omschrijving), 'mengsel', r.deel_mengsel_id is not null,
                   'prijs', private.mengsel_regel_prijs(r)) order by r.volgorde)
            from public.mengsel_regels r
            left join public.artikelen a on a.id = r.artikel_id
            left join public.inkoopproducten i on i.id = r.inkoopproduct_id
            left join public.mengsels d on d.id = r.deel_mengsel_id
           where r.mengsel_id = m.id)
  from public.mengsels m
  where (select private.mag_marges());
$$;

select private.mengsel_kostprijzen_bijwerken();
