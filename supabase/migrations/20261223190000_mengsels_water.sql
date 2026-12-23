-- Water in een gebakken mengsel kost niets en verdampt in de oven: het staat wel in het
-- recept, maar telt niet mee in het gewicht en de kostprijs per kg.

create or replace function private.mengsel_regel_gewicht(r public.mengsel_regels)
returns numeric language sql immutable set search_path to '' as $function$
  select case when lower(btrim(r.ingredient)) = 'water' then 0
              else coalesce(r.kg, r.hoeveelheid * case r.eenheid when 'gram' then 0.001 when 'schep' then 0.1 when 'schepje' then 0.05 end) end;
$function$;

create or replace function private.mengsel_regel_prijs(r public.mengsel_regels, diepte integer default 0)
returns numeric language plpgsql stable security definer set search_path to '' as $function$
declare v numeric; v_kg numeric; v_kost numeric; s public.mengsel_regels; p numeric;
begin
  if r.vraag is not null or diepte > 5 then return null; end if;
  if lower(btrim(r.ingredient)) = 'water' then return 0; end if;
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
end $function$;
