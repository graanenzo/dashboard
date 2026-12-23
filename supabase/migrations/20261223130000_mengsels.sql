-- Mengsels: recepten met ingrediënten die aan losse producten hangen, en verpakkingen die bij een
-- mengsel horen. De berekende inkoopprijs komt in artikelen.inkoopprijs (inkoop_bron "recept ...").
-- Bewust los van stuklijst: daarmee zou de kassa ook grondstoffen van de voorraad afboeken.
-- De recepten zelf staan alleen in de database, want deze repo is openbaar.

create table public.mengsels (
  id uuid primary key default gen_random_uuid(),
  naam text not null unique check (length(btrim(naam)) > 0),
  vraag text, -- zolang hier iets staat, wordt er geen inkoopprijs berekend
  aangemaakt_op timestamptz not null default now()
);

create table public.mengsel_regels (
  id uuid primary key default gen_random_uuid(),
  mengsel_id uuid not null references public.mengsels(id) on delete cascade,
  volgorde integer not null default 0,
  ingredient text not null,
  kg numeric not null check (kg > 0),
  artikel_id uuid references public.artikelen(id) on delete restrict,
  inkoopproduct_id uuid references public.inkoopproducten(id) on delete restrict, -- alleen als er geen artikel met deze prijs is
  deel_mengsel_id uuid references public.mengsels(id) on delete restrict,         -- mengsel in een mengsel
  vraag text,
  check (num_nonnulls(inkoopproduct_id, deel_mengsel_id) <= 1),
  check (deel_mengsel_id is distinct from mengsel_id),
  unique (mengsel_id, ingredient)
);
create index on public.mengsel_regels (artikel_id);
create index on public.mengsel_regels (inkoopproduct_id);
create index on public.mengsel_regels (deel_mengsel_id);

create table public.mengsel_producten (
  artikel_id uuid primary key references public.artikelen(id) on delete cascade,
  mengsel_id uuid not null references public.mengsels(id) on delete cascade
);
create index on public.mengsel_producten (mengsel_id);

do $$
declare t text;
begin
  foreach t in array array['mengsels', 'mengsel_regels', 'mengsel_producten'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon', t);
    execute format('create policy admin on public.%I for all to authenticated using ((select public.is_admin())) with check ((select public.is_admin()))', t);
  end loop;
end $$;

-- Prijs per kg van één regel; null als die nog niet bekend is.
create function private.mengsel_regel_prijs(r public.mengsel_regels, diepte integer default 0)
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
      v_kg := v_kg + s.kg; v_kost := v_kost + s.kg * p;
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

-- Zet de berekende inkoopprijs bij de verpakkingen. Een met de hand ingevulde prijs blijft staan.
create function private.mengsel_kostprijzen_bijwerken()
returns void language sql security definer set search_path to '' as $$
  with regel as (
    select r.mengsel_id, r.kg, private.mengsel_regel_prijs(r) as prijs, a.inkoop_datum
    from public.mengsel_regels r left join public.artikelen a on a.id = r.artikel_id
  ), kost as (
    select m.id, m.naam,
           case when m.vraag is null and bool_and(r.prijs is not null) then sum(r.kg * r.prijs) / sum(r.kg) end as per_kg,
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

-- Loopt mee bij elke prijswijziging. Een fout hierin mag het opslaan zelf nooit tegenhouden.
create function private.mengsel_kostprijzen_trigger()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if pg_trigger_depth() > 1 then return null; end if;
  begin
    perform private.mengsel_kostprijzen_bijwerken();
  exception when others then
    raise warning 'Kostprijs mengsels niet bijgewerkt: %', sqlerrm;
  end;
  return null;
end $$;

create trigger mengsel_kostprijzen after update of inkoopprijs, netto_gram on public.artikelen
  for each statement execute function private.mengsel_kostprijzen_trigger();
create trigger mengsel_kostprijzen after update of prijs_per_kg on public.inkoopproducten
  for each statement execute function private.mengsel_kostprijzen_trigger();
create trigger mengsel_kostprijzen after insert or update or delete on public.mengsels
  for each statement execute function private.mengsel_kostprijzen_trigger();
create trigger mengsel_kostprijzen after insert or update or delete on public.mengsel_regels
  for each statement execute function private.mengsel_kostprijzen_trigger();
create trigger mengsel_kostprijzen after insert or update or delete on public.mengsel_producten
  for each statement execute function private.mengsel_kostprijzen_trigger();

-- Voor het dashboard: elk mengsel met zijn producten en regels. Alleen voor het admin-account.
create function public.mengsel_overzicht()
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
  where (select private.mag_marges());
$$;
revoke all on function public.mengsel_overzicht() from public, anon;
grant execute on function public.mengsel_overzicht() to authenticated, service_role;
revoke all on function private.mengsel_regel_prijs(public.mengsel_regels, integer) from public, anon, authenticated;
revoke all on function private.mengsel_kostprijzen_bijwerken() from public, anon, authenticated;
