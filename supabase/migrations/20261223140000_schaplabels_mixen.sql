-- Schaplabels: losse mixen met een recept in scheppen of gram, letterlijk zoals opgegeven.
-- Alleen mengsels met schaplabel = true zijn leesbaar voor medewerkers; het Mengboek blijft admin.
-- De prijs staat hier niet: die komt altijd uit artikelen, via mengsel_producten.
-- De recepten zelf staan alleen in de database, want deze repo is openbaar.

alter table public.mengsels
  add column schaplabel boolean not null default false,
  add column raw boolean not null default false,
  add column label_gram integer check (label_gram > 0),
  add column voorkant text,
  add column allergenen text,
  add column herkomst text,
  add column opmerking text;

alter table public.mengsel_regels
  alter column kg drop not null,
  add column hoeveelheid numeric check (hoeveelheid > 0),
  add column eenheid text check (eenheid in ('gram', 'schep', 'schepje')),
  add constraint mengsel_regels_hoeveelheid_eenheid check ((hoeveelheid is null) = (eenheid is null)),
  add constraint mengsel_regels_kg_of_hoeveelheid check (num_nonnulls(kg, hoeveelheid) >= 1);

create policy medewerkers_schaplabels on public.mengsels for select to authenticated
  using (schaplabel and (select public.is_actieve_medewerker()));
create policy medewerkers_schaplabels on public.mengsel_regels for select to authenticated
  using ((select public.is_actieve_medewerker())
         and exists (select 1 from public.mengsels m where m.id = mengsel_id and m.schaplabel));
create policy medewerkers_schaplabels on public.mengsel_producten for select to authenticated
  using ((select public.is_actieve_medewerker())
         and exists (select 1 from public.mengsels m where m.id = mengsel_id and m.schaplabel));

-- Zonder gewicht per regel is er geen kostprijs; een lege kg mag niet stil worden overgeslagen.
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
    select p.artikel_id, round(k.per_kg * a.netto_gram / 1000, 2) as prijs, k.datum, 'recept ' || k.naam as bron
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

-- Het scherm Mengsels toont alleen het Mengboek; de schaplabelmixen hebben geen kg per regel.
create or replace function public.mengsel_overzicht()
returns table (id uuid, naam text, vraag text, producten uuid[], regels jsonb)
language sql stable security definer set search_path to '' as $$
  select m.id, m.naam, m.vraag,
         array(select p.artikel_id from public.mengsel_producten p where p.mengsel_id = m.id),
         (select jsonb_agg(jsonb_build_object(
                   'ingredient', r.ingredient, 'kg', r.kg, 'vraag', r.vraag,
                   'product', coalesce(d.naam, a.naam, i.omschrijving), 'mengsel', r.deel_mengsel_id is not null,
                   'prijs', private.mengsel_regel_prijs(r)) order by r.volgorde)
            from public.mengsel_regels r
            left join public.artikelen a on a.id = r.artikel_id
            left join public.inkoopproducten i on i.id = r.inkoopproduct_id
            left join public.mengsels d on d.id = r.deel_mengsel_id
           where r.mengsel_id = m.id)
  from public.mengsels m
  where (select private.mag_marges()) and not m.schaplabel;
$$;
